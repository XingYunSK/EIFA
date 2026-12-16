import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';
import 'package:omi/services/auth/auth_token_result.dart';
import 'package:omi/services/hollamuse_session.dart';

class HollamuseAuthException implements Exception {
  const HollamuseAuthException(this.status);
  final int status;
}

final class HollamuseAuth implements AuthTokenGateway {
  static final instance = HollamuseAuth();
  static const _pairingCode = String.fromEnvironment('HOLLAMUSE_DEV_PAIRING');
  static bool get localPairing =>
      kDebugMode && !AppBrand.chinaRelease && Env.profile == AppEnvironmentProfile.localDev && _pairingCode.isNotEmpty;
  static bool get enabled => localPairing || (AppBrand.chinaRelease && Env.profile != AppEnvironmentProfile.localDev);
  HollamuseAuth({http.Client? client, HollaMuseSession? center})
      : _client = client ?? http.Client(),
        _center = center ?? HollaMuseSession.instance;
  final HollaMuseSession _center;
  final http.Client _client;
  final _changes = StreamController<String?>.broadcast();
  Stream<String?> get changes => _changes.stream;
  String? _token;
  String? _uid;
  String? _provider;
  DateTime? _expires;
  int _generation = 0;

  @override
  AuthUserSnapshot? get currentUser => _uid == null ? null : AuthUserSnapshot(uid: _uid!);

  Future<Map<String, dynamic>> _post(String path, {Map<String, String>? body, String? token}) async {
    final base = Env.apiBaseUrl!.replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/v1/hollamuse/auth/$path');
    if (localPairing) {
      Env.validateStartupRouting(productionFamily: false);
    } else if (uri.scheme != 'https' || (AppBrand.chinaRelease && !Env.isHollamuseApiAuthority(uri))) {
      throw StateError('Untrusted Hollamuse login endpoint');
    }
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body ?? {});
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    final response = await _client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) throw HollamuseAuthException(response.statusCode);
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> band(String action, String device, String owner, {String? previous}) async {
    final token = _token;
    if (owner != _uid || token == null) throw StateError('请重新登录');
    try {
      final result = await _post('es100', token: token, body: {
        'action': action,
        'device': device,
        if (previous != null) 'previous_owner': previous,
      });
      if (owner != _uid || token != _token) throw StateError('账号已切换，请重试');
      return result;
    } on TimeoutException {
      throw StateError('核验手环超时，请检查网络后重试');
    } on http.ClientException {
      throw StateError('无法连接手环服务，请检查网络后重试');
    }
  }

  String? _accountId;
  String? centerAccount(String owner) => owner == _uid ? _accountId : null;

  Future<void> connectCenter() async {
    final generation = ++_generation;
    final saved = await _center.saved();
    final account = saved?['account_id'];
    if (account is! String || account.isEmpty) throw const HollaMuseError(401, '请重新登录');
    final access = await _center.token(account);
    Map<String, dynamic> data;
    try {
      data = await _post('center/exchange', token: access);
    } on HollamuseAuthException catch (error) {
      if (error.status == 409) throw const HollaMuseError(409, '账号编号冲突，请联系支持');
      if (error.status != 401) rethrow;
      final refreshed = await _center.token(account, rejected: access);
      try {
        data = await _post('center/exchange', token: refreshed);
      } on HollamuseAuthException catch (retry) {
        if (retry.status != 401) rethrow;
        await _center.forget();
        throw const HollaMuseError(401, '登录已失效，请重新登录');
      }
    }
    if (generation != _generation ||
        data['provider'] != 'center' ||
        data['account_id'] != account ||
        data['uid'] != 'hm_$account' ||
        data['token'] is! String ||
        !(data['token'] as String).startsWith('hm1_')) {
      throw StateError('Account center owner mismatch');
    }
    _apply(data, data['token'] as String);
  }

  void _apply(Map<String, dynamic> data, String token) {
    final uid = data['uid'] as String;
    final expires = DateTime.fromMillisecondsSinceEpoch((data['expires_at'] as int) * 1000);
    final prefs = SharedPreferencesUtil();
    if (prefs.uid != uid) {
      prefs.clearUserDisplayCache();
      prefs.onboardingCompleted = false;
    }
    _provider = data['provider'] as String;
    _accountId = data['account_id'] as String?;
    _uid = uid;
    _token = token;
    _expires = expires;
    prefs.uid = uid;
    prefs.tokenExpirationTime = expires.millisecondsSinceEpoch;
    prefs.authToken = token;
    _changes.add(uid);
  }

  Future<String?> restore() async {
    final prefs = SharedPreferencesUtil();
    final token = prefs.authToken;
    if (localPairing) {
      try {
        final data = await _post('pair', body: {'code': _pairingCode});
        _apply(data, data['token'] as String);
        return _token;
      } on HollamuseAuthException catch (error) {
        if (error.status != 401) rethrow;
      } on TimeoutException {
        // Existing paired devices can still restore their cached session.
      } on http.ClientException {
        // Continue with the normal offline restore path.
      }
    }
    if (!token.startsWith('hm1_')) return null;
    final generation = ++_generation;
    try {
      final data = await _post('session', token: token).timeout(const Duration(seconds: 5));
      if (generation != _generation || prefs.authToken != token) return null;
      if (!localPairing &&
          (data['provider'] != 'center' || data['account_id'] == null || data['uid'] != 'hm_${data['account_id']}')) {
        prefs.clearUserDisplayCache();
        return null;
      }
      if (prefs.uid.isNotEmpty && data['uid'] != prefs.uid) {
        prefs.clearUserDisplayCache();
        return null;
      }
      _apply(data, token);
      return token;
    } on HollamuseAuthException catch (error) {
      if (error.status == 401) {
        if (generation == _generation) prefs.clearUserDisplayCache();
        return null;
      }
      if (error.status < 500) return null;
    } on TimeoutException {
      // Use the existing owner's cached session during a connectivity outage.
    } on http.ClientException {
      // Same offline startup path as a timeout.
    }
    if (generation != _generation ||
        prefs.authToken != token ||
        !prefs.uid.startsWith('hm_') ||
        prefs.tokenExpirationTime <= DateTime.now().millisecondsSinceEpoch) {
      return null;
    }
    if (!localPairing) {
      final saved = await _center.saved();
      if (saved == null || generation != _generation || 'hm_${saved['account_id']}' != prefs.uid) return null;
      _accountId = saved['account_id'] as String;
      _provider = 'center';
    }
    _uid = prefs.uid;
    _token = token;
    _expires = DateTime.fromMillisecondsSinceEpoch(prefs.tokenExpirationTime);
    return token;
  }

  @override
  Future<RefreshedAuthToken?> forceRefresh() async {
    final token = _token;
    if (token == null || !_expires!.isAfter(DateTime.now())) return null;
    try {
      final data = await _post('session', token: token);
      if (token != _token || data['uid'] != _uid) return null;
      _provider = data['provider'] as String;
      return RefreshedAuthToken(token: token, expirationTime: _expires);
    } on HollamuseAuthException catch (error) {
      if (error.status == 401) return null;
      rethrow;
    }
  }

  @override
  Future<void> signOut() async {
    ++_generation;
    final token = _token;
    final center = _accountId != null || (AppBrand.chinaRelease && _provider == null);
    _token = _uid = _provider = _accountId = null;
    _expires = null;
    _changes.add(null);
    if (center) {
      try {
        await _center.logout();
      } on Exception {/* Revocation is retried before the next sign-in. */}
    }
    if (token == null) return;
    try {
      await _post('logout', token: token).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Local sign-out must still complete when the server is unreachable.
    }
  }
}

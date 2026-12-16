import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';
import 'package:omi/services/auth/auth_token_result.dart';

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
  HollamuseAuth({http.Client? client}) : _client = client ?? http.Client();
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
    final response = await _client
        .post(uri,
            headers: {
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(body ?? {}))
        .timeout(const Duration(seconds: 10));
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

  Future<void> sendCode(String phone) async {
    await _post('sms/send', body: {'phone': phone});
  }

  Future<void> login({String? phone, String? code, String? password, String invite = ''}) async {
    final generation = ++_generation;
    final Map<String, dynamic> data;
    if (phone != null) {
      data = await _post(code == null ? 'password' : 'sms/verify', body: {
        'phone': phone,
        if (code != null) 'code': code,
        if (password != null) 'password': password,
        if (invite.isNotEmpty) 'invite': invite,
      });
    } else {
      final nonce = (await _post('apple/nonce'))['nonce'] as String;
      final credential = await SignInWithApple.getAppleIDCredential(scopes: [], nonce: nonce);
      data = await _post('apple', body: {'nonce': nonce, 'identity_token': credential.identityToken!});
    }
    if (generation != _generation) throw StateError('Login cancelled');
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
      if (!localPairing && data['provider'] == 'development') {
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

  Future<void> revokeApple() async {
    if (_provider == null) await forceRefresh();
    if (_provider == 'sms') return;
    final token = _token!;
    final credential = await SignInWithApple.getAppleIDCredential(scopes: []);
    if (_token != token) throw StateError('Account changed');
    await _post('apple/revoke', token: token, body: {'code': credential.authorizationCode});
    if (_token != token) throw StateError('Account changed');
  }

  @override
  Future<void> signOut() async {
    ++_generation;
    final token = _token;
    _token = _uid = _provider = null;
    _expires = null;
    _changes.add(null);
    if (token == null) return;
    try {
      await _post('logout', token: token).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Local sign-out must still complete when the server is unreachable.
    }
  }
}

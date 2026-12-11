import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';

class HollaMuseError implements Exception {
  const HollaMuseError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class HollaMuseSession {
  static final instance = HollaMuseSession();
  static final origin = Uri.parse(Env.hollamuseOrigin);
  static const _storage = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked));
  String get _key => 'hollamuse.login.${origin.authority}';
  String get _revokeKey => '$_key.pending_revoke';
  Future<void> _pending = Future.value();
  final _client = createClient();

  static http.Client createClient() {
    final context = securityContext();
    return context == null ? http.Client() : IOClient(HttpClient(context: context));
  }

  static SecurityContext? securityContext() {
    const pem = String.fromEnvironment('HOLLAMUSE_LOCAL_CA_PEM');
    if (!Env.usesHollaMuseGateway || Env.profile != AppEnvironmentProfile.localDev) return null;
    final context = SecurityContext(withTrustedRoots: true);
    if (pem.isEmpty) throw StateError('HollaMuse local iOS requires the gateway CA.');
    // The bundled Dart runtime loads PEM trust anchors, including on iOS.
    context.setTrustedCertificatesBytes(base64Decode(pem));
    return context;
  }

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<Map<String, dynamic>?> saved() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body, String? bearer}) async {
    if (origin.scheme != 'https') throw StateError('HollaMuse requires HTTPS');
    final req = http.Request(body == null ? 'GET' : 'POST', origin.resolve(path))..followRedirects = false;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    if (bearer != null) req.headers['Authorization'] = 'Bearer $bearer';
    final response = await _client.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 30));
    final data = response.bodyBytes.isEmpty || !(response.headers['content-type'] ?? '').contains('json')
        ? null
        : jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = data is Map ? data['detail'] : null;
      final message = detail is Map ? detail['message'] : detail;
      throw HollaMuseError(response.statusCode, message is String ? message : '请求失败 (${response.statusCode})');
    }
    if (response.statusCode == 204) return <String, dynamic>{};
    if (data is! Map<String, dynamic>) throw const HollaMuseError(502, '账号服务返回格式异常，请重试');
    return data;
  }

  Future<void> _save(Map<String, dynamic> data, String masked) async {
    final ttl = data['expires_in'] as int;
    await _storage.write(
        key: _key,
        value: jsonEncode({
          'account_id': data['account_id'] as String,
          'access_token': data['access_token'] as String,
          'refresh_token': data['refresh_token'] as String,
          'expires': DateTime.now().millisecondsSinceEpoch + ttl * 1000,
          'masked_phone': masked,
        }));
  }

  Future<void> login(String phone, String code, String version, String invite) => _serial(() async {
        await _flushRevocation();
        final data = await request('/api/auth/mobile/login', body: {
          'phone': phone,
          'code': code,
          'terms_accepted': true,
          'terms_version': version,
          if (invite.isNotEmpty) 'invite_code': invite,
        });
        await _save(data, '${phone.substring(0, 3)}****${phone.substring(7)}');
      });

  Future<String> token(String owner, {String? rejected}) => _serial(() async {
        final data = await saved();
        if (data == null || 'hm_${data['account_id']}' != owner) throw const HollaMuseError(401, '请重新登录');
        final current = data['access_token'] as String;
        if (current != rejected && (data['expires'] as int) > DateTime.now().millisecondsSinceEpoch + 60000) {
          return current;
        }
        try {
          final next = await request('/api/auth/mobile-link/refresh', body: {'refresh_token': data['refresh_token']});
          if (next['account_id'] != data['account_id']) throw const HollaMuseError(401, '账号已变更，请重新登录');
          await _save(next, data['masked_phone'] as String);
          return next['access_token'] as String;
        } on HollaMuseError catch (error) {
          if (error.status == 401 || error.status == 403) await _storage.delete(key: _key);
          rethrow;
        }
      });

  Future<void> forget() => _serial(() => _storage.delete(key: _key));

  Future<void> _flushRevocation() async {
    final token = await _storage.read(key: _revokeKey);
    if (token == null) return;
    await request('/api/auth/mobile-link/revoke', body: {'refresh_token': token});
    await _storage.delete(key: _revokeKey);
  }

  Future<void> logout() => _serial(() async {
        final data = await saved();
        if (data == null) return;
        await _storage.write(key: _revokeKey, value: data['refresh_token'] as String);
        await _storage.delete(key: _key);
        try {
          await _flushRevocation();
        } on Exception {
          // Retry the persisted revocation before the next login.
        }
      });
}

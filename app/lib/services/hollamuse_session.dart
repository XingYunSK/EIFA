import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';

class HollaMuseError implements Exception {
  const HollaMuseError(this.status, this.message, {this.code});
  final int status;
  final String message;
  final String? code;
  @override
  String toString() => message;
}

class HollaMuseAuthStep {
  const HollaMuseAuthStep({
    required this.completed,
    this.flowId,
    this.browserCookie,
    this.wechatProfile,
    this.termsVersion,
  });
  final bool completed;
  final String? flowId;
  final String? browserCookie;
  final Map<String, dynamic>? wechatProfile;
  final String? termsVersion;
}

class HollaMuseSession {
  static final instance = HollaMuseSession();
  static final origin = Uri.parse(Env.hollamuseOrigin);
  static const _storage = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked));
  String get _key => 'hollamuse.login.${origin.authority}';
  String get _revokeKey => '$_key.pending_revoke';
  Future<void> _pending = Future.value();
  final _client = createClient();
  http.Client? _gatewayClient;

  static http.Client createClient({Uri? target}) {
    if (!_isPrivateHost((target ?? origin).host)) return http.Client();
    final context = securityContext();
    return context == null ? http.Client() : IOClient(HttpClient(context: context));
  }

  static http.Client _createGatewayClient() {
    final gateway = Uri.parse(Env.hollamuseApiBaseUrl);
    if (!_isPrivateHost(gateway.host)) return http.Client();
    final context = securityContext();
    return context == null ? http.Client() : IOClient(HttpClient(context: context));
  }

  static bool _isPrivateHost(String host) =>
      host == 'localhost' ||
      host == '127.0.0.1' ||
      host == '::1' ||
      host.startsWith('10.') ||
      host.startsWith('192.168.');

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
    if (raw != null) return jsonDecode(raw) as Map<String, dynamic>;
    return null;
  }

  static String? _extractCookie(String? setCookieHeader, String name) {
    if (setCookieHeader == null || setCookieHeader.isEmpty) return null;
    final match = RegExp('(?:^|,\\s*)${RegExp.escape(name)}=([^;,\\r\\n]+)').firstMatch(setCookieHeader);
    return match?.group(1);
  }

  static String _maskLabel(String value) {
    if (RegExp(r'^1\d{10}$').hasMatch(value)) {
      return '${value.substring(0, 3)}****${value.substring(7)}';
    }
    return value;
  }

  Future<({Map<String, dynamic> data, String? setCookie})> _rawRequest(
    String path, {
    Map<String, dynamic>? body,
    String? bearer,
    String? cookie,
    bool sendOrigin = false,
  }) async {
    final isGatewayPath = path.startsWith('/omi/');
    final Uri target;
    final http.Client client;
    if (isGatewayPath) {
      final base = Uri.parse(Env.hollamuseApiBaseUrl);
      if (base.scheme != 'https') throw StateError('HollaMuse requires HTTPS');
      target = base.resolve(path.substring('/omi/'.length));
      client = _gatewayClient ??= _createGatewayClient();
    } else {
      if (origin.scheme != 'https') throw StateError('HollaMuse requires HTTPS');
      target = origin.resolve(path);
      client = _client;
    }
    final req = http.Request(body == null ? 'GET' : 'POST', target)..followRedirects = false;
    if (sendOrigin && !isGatewayPath) {
      req.headers['Origin'] = '${origin.scheme}://${origin.authority}';
    }
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    if (bearer != null) req.headers['Authorization'] = 'Bearer $bearer';
    if (cookie != null) req.headers['Cookie'] = cookie;
    final response = await client.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 30));
    final data = response.bodyBytes.isEmpty || !(response.headers['content-type'] ?? '').contains('json')
        ? null
        : jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = data is Map ? data['detail'] : null;
      final message = detail is Map ? detail['message'] : detail;
      final code = detail is Map && detail['code'] is String ? detail['code'] as String : null;
      throw HollaMuseError(response.statusCode, message is String ? message : '请求失败 (${response.statusCode})', code: code);
    }
    if (response.statusCode == 204) return (data: <String, dynamic>{}, setCookie: response.headers['set-cookie']);
    if (data is! Map<String, dynamic>) throw const HollaMuseError(502, '账号服务返回格式异常，请重试');
    return (data: data, setCookie: response.headers['set-cookie']);
  }

  Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body, String? bearer}) async {
    final res = await _rawRequest(path, body: body, bearer: bearer);
    return res.data;
  }

  Future<void> _save(Map<String, dynamic> data, String masked, {String mode = 'mobile'}) async {
    final ttl = data['expires_in'] as int;
    await _storage.write(
        key: _key,
        value: jsonEncode({
          'account_id': data['account_id'] as String,
          'access_token': data['access_token'] as String,
          'refresh_token': data['refresh_token'] as String,
          'expires': DateTime.now().millisecondsSinceEpoch + ttl * 1000,
          'masked_phone': masked,
          'auth_mode': mode,
        }));
  }

  Future<void> _saveCookieSession(Map<String, dynamic> data, String refreshToken, {String fallbackLabel = ''}) async {
    final user = data['user'] is Map<String, dynamic> ? data['user'] as Map<String, dynamic> : null;
    final accountId = (user?['id'] ?? data['account_id']) as String?;
    final accessToken = (data['token'] ?? data['access_token']) as String?;
    if (accountId == null || accessToken == null) {
      throw const HollaMuseError(502, '账号服务返回格式异常，请重试');
    }
    final labelSource = (user?['phone'] as String?) ??
        (user?['username'] as String?) ??
        (user?['email'] as String?) ??
        fallbackLabel;
    await _save(
      {
        'account_id': accountId,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': (data['expires_in'] as int?) ?? 3600,
      },
      _maskLabel(labelSource),
      mode: 'cookie',
    );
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
        await _save(data, _maskLabel(phone));
      });

  Future<HollaMuseAuthStep> passwordLogin(String identifier, String password) => _serial(() async {
        await _flushRevocation();
        final res = await _rawRequest(
          '/api/users/login',
          body: {'identifier': identifier, 'password': password},
          sendOrigin: true,
        );
        if (res.data['status'] == 'phone_required') {
          final browserCookie = _extractCookie(res.setCookie, 'auth_browser');
          final flowId = res.data['flow_id'] as String?;
          if (browserCookie == null || flowId == null) {
            throw const HollaMuseError(502, '账号服务未返回绑定会话，请重试');
          }
          return HollaMuseAuthStep(
            completed: false,
            flowId: flowId,
            browserCookie: browserCookie,
            wechatProfile: res.data['wechat_profile'] as Map<String, dynamic>?,
            termsVersion: res.data['terms_version'] as String?,
          );
        }
        final refreshToken = _extractCookie(res.setCookie, 'auth_refresh');
        if (refreshToken == null) throw const HollaMuseError(502, '账号服务未返回登录凭证，请重试');
        await _saveCookieSession(res.data, refreshToken, fallbackLabel: identifier);
        return const HollaMuseAuthStep(completed: true);
      });

  Future<void> sendBindPhoneSms(String phone, String flowId, String browserCookie) async {
    await _rawRequest(
      '/api/users/sms/send-code',
      body: {'phone': phone, 'code_type': 'bind_phone', 'flow_id': flowId},
      cookie: 'auth_browser=$browserCookie',
      sendOrigin: true,
    );
  }

  Future<void> completePhoneFlow({
    required String flowId,
    required String browserCookie,
    required String phone,
    required String code,
    required String termsVersion,
    bool confirmBinding = false,
    String invite = '',
  }) =>
      _serial(() async {
        await _flushRevocation();
        final res = await _rawRequest(
          '/api/auth/flows/$flowId/phone',
          body: {
            'phone': phone,
            'code': code,
            'terms_accepted': true,
            'terms_version': termsVersion,
            'confirm_binding': confirmBinding,
            if (invite.isNotEmpty) 'invite_code': invite,
          },
          cookie: 'auth_browser=$browserCookie',
          sendOrigin: true,
        );
        final refreshToken = _extractCookie(res.setCookie, 'auth_refresh');
        if (refreshToken == null) throw const HollaMuseError(502, '账号绑定未返回有效凭证，请重试');
        await _saveCookieSession(res.data, refreshToken, fallbackLabel: phone);
      });

  Future<String> token(String owner, {String? rejected}) => _serial(() async {
        final data = await saved();
        if (data == null || 'hm_${data['account_id']}' != owner) throw const HollaMuseError(401, '请重新登录');
        final current = data['access_token'] as String;
        if (current != rejected && (data['expires'] as int) > DateTime.now().millisecondsSinceEpoch + 60000) {
          return current;
        }
        try {
          if (data['auth_mode'] == 'cookie') {
            final res = await _rawRequest(
              '/api/auth/refresh',
              body: <String, dynamic>{},
              cookie: 'auth_refresh=${data['refresh_token']}',
              sendOrigin: true,
            );
            final user = res.data['user'] is Map<String, dynamic> ? res.data['user'] as Map<String, dynamic> : null;
            final nextId = (user?['id'] ?? res.data['account_id']) as String?;
            if (nextId != data['account_id']) throw const HollaMuseError(401, '账号已变更，请重新登录');
            final nextRefresh = _extractCookie(res.setCookie, 'auth_refresh') ?? data['refresh_token'] as String;
            await _saveCookieSession(res.data, nextRefresh, fallbackLabel: data['masked_phone'] as String);
            return (res.data['token'] ?? res.data['access_token']) as String;
          }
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
    final raw = await _storage.read(key: _revokeKey);
    if (raw == null) return;
    String? token = raw;
    String mode = 'mobile';
    if (raw.startsWith('{')) {
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      token = parsed['refresh_token'] as String?;
      mode = (parsed['auth_mode'] as String?) ?? 'mobile';
    }
    if (token != null) {
      if (mode == 'cookie') {
        await _rawRequest('/api/auth/logout', body: <String, dynamic>{}, cookie: 'auth_refresh=$token', sendOrigin: true);
      } else {
        await request('/api/auth/mobile-link/revoke', body: {'refresh_token': token});
      }
    }
    await _storage.delete(key: _revokeKey);
  }

  Future<void> logout() => _serial(() async {
        final data = await saved();
        if (data == null) return;
        await _storage.write(
          key: _revokeKey,
          value: jsonEncode({
            'refresh_token': data['refresh_token'] as String,
            'auth_mode': (data['auth_mode'] as String?) ?? 'mobile',
          }),
        );
        await _storage.delete(key: _key);
        try {
          await _flushRevocation();
        } on Exception {
          // Retry the persisted revocation before the next login.
        }
      });
}

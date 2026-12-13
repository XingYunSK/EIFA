import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:omi/backend/http/shared.dart';
import 'package:omi/env/env.dart';
import 'package:omi/utils/logger.dart';

class Es100BoundToOtherAccountException implements Exception {
  const Es100BoundToOtherAccountException({
    required this.hardwareId,
    this.message = '这台手环已关联到其他账号',
  });

  final String hardwareId;
  final String message;

  @override
  String toString() => message;
}

class Es100CloudException implements Exception {
  const Es100CloudException({
    required this.message,
    this.statusCode,
    this.code,
  });

  final int? statusCode;
  final String? code;
  final String message;

  @override
  String toString() => message;
}

enum Es100CloudDeviceStatus { unbound, owned, boundToOther }

class Es100ClaimResult {
  const Es100ClaimResult({
    required this.hardwareId,
    required this.bound,
    required this.transferred,
  });

  final String hardwareId;
  final bool bound;
  final bool transferred;
}

typedef Es100HttpHandler = Future<http.Response?> Function({
  required String url,
  required String method,
  required String body,
  required Duration timeout,
});

class Es100DeviceApi {
  @visibleForTesting
  static Es100HttpHandler? testCallOverride;

  static bool get isConfigured {
    if (testCallOverride != null) return true;
    try {
      return Env.apiBaseUrl?.trim().isNotEmpty == true;
    } catch (_) {
      return false;
    }
  }

  static String get _baseUrl {
    final override = testCallOverride != null ? 'https://es100.test/' : (Env.apiBaseUrl ?? '');
    if (override.isEmpty) return '';
    return override.endsWith('/') ? override : '$override/';
  }

  static Future<http.Response?> _request({
    required String path,
    required String method,
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final baseUrl = _baseUrl;
    if (baseUrl.isEmpty) return null;
    final url = '${baseUrl}v1/es100/devices$path';
    final payload = body == null ? '' : jsonEncode(body);
    final testHandler = testCallOverride;
    if (testHandler != null) {
      return testHandler(url: url, method: method, body: payload, timeout: timeout);
    }
    return makeApiCall(
      url: url,
      headers: body == null ? {} : {'Content-Type': 'application/json'},
      body: payload,
      method: method,
      timeout: timeout,
      retries: 0,
      signOutOn401: false,
    );
  }

  static ({String? code, String? message}) _parseErrorDetail(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is Map) {
          return (
            code: detail['code'] as String?,
            message: detail['message'] as String?,
          );
        }
        if (detail is String && detail.trim().isNotEmpty) {
          return (code: null, message: detail.trim());
        }
        final msg = decoded['message'];
        if (msg is String && msg.trim().isNotEmpty) {
          return (code: null, message: msg.trim());
        }
      }
    } catch (_) {}
    return (code: null, message: null);
  }

  static Future<Es100ClaimResult> claimDevice({
    required String hardwareId,
    required bool forceTransfer,
    required bool wipedRecordings,
    String? localDeviceId,
  }) async {
    if (!isConfigured) {
      return Es100ClaimResult(hardwareId: hardwareId, bound: true, transferred: forceTransfer);
    }
    final response = await _request(
      path: '/${Uri.encodeComponent(hardwareId)}/claim',
      method: 'POST',
      body: {
        'force_transfer': forceTransfer,
        'wiped_recordings': wipedRecordings,
        if (localDeviceId != null && localDeviceId.isNotEmpty) 'local_device_id': localDeviceId,
      },
    );
    if (response == null) {
      throw const Es100CloudException(
        code: 'network_unavailable',
        message: '无法验证手环绑定状态，请检查网络后重试',
      );
    }
    if (response.statusCode == 409) {
      final detail = _parseErrorDetail(response);
      if (detail.code == 'bound_to_other_account') {
        throw Es100BoundToOtherAccountException(
          hardwareId: hardwareId,
          message: detail.message ?? '这台手环已关联到其他账号',
        );
      }
      throw Es100CloudException(
        statusCode: response.statusCode,
        code: detail.code,
        message: detail.message ?? '这台手环当前无法绑定',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = _parseErrorDetail(response);
      throw Es100CloudException(
        statusCode: response.statusCode,
        code: detail.code,
        message: detail.message ??
            (response.statusCode == 401 ? '登录状态已失效，请重新登录后重试' : '手环绑定失败，请稍后重试'),
      );
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    return Es100ClaimResult(
      hardwareId: (json['hardware_id'] as String?) ?? hardwareId,
      bound: json['bound'] != false,
      transferred: json['transferred'] == true,
    );
  }

  static Future<void> unbindDevice({required String hardwareId}) async {
    if (!isConfigured) return;
    final response = await _request(
      path: '/${Uri.encodeComponent(hardwareId)}/unbind',
      method: 'POST',
      timeout: const Duration(seconds: 10),
    );
    if (response == null) {
      Logger.debug('ES100 unbind request received no response for $hardwareId');
      return;
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    final detail = _parseErrorDetail(response);
    Logger.debug('ES100 unbind status=${response.statusCode} code=${detail.code}');
  }

  static Future<Es100CloudDeviceStatus?> getDeviceStatus({required String hardwareId}) async {
    if (!isConfigured) return null;
    final response = await _request(
      path: '/${Uri.encodeComponent(hardwareId)}',
      method: 'GET',
      timeout: const Duration(seconds: 10),
    );
    if (response == null) return null;
    if (response.statusCode == 401) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      return switch (json['status']) {
        'owned' => Es100CloudDeviceStatus.owned,
        'unbound' => Es100CloudDeviceStatus.unbound,
        'bound_to_other' => Es100CloudDeviceStatus.boundToOther,
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }
}

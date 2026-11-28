import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:omi/backend/http/shared.dart';
import 'package:omi/env/env.dart';
import 'package:omi/models/custom_stt_config.dart';
import 'package:omi/models/stt_provider.dart';
import 'package:omi/models/stt_result.dart';
import 'package:omi/services/auth_service.dart';
import 'package:omi/services/sockets/pure_polling.dart';

const localBindingSttIdentity = 'local-binding:backend';

/// The backend advertises availability only, never provider credentials.
Future<CustomSttConfig?> loadLocalBindingSttConfig({required String language}) async {
  final url = '${Env.apiBaseUrl}v1/stt/local-binding';
  final response = await sendUncaughtApiCall(
    url: url,
    headers: {},
    body: '',
    method: 'GET',
    timeout: const Duration(seconds: 10),
    retries: 0,
  );
  if (response.statusCode != 200) {
    throw http.ClientException('Local STT configuration failed (HTTP ${response.statusCode})');
  }
  final payload = jsonDecode(response.body) as Map<String, dynamic>;
  final enabled = payload['enabled'] as bool;
  final models = (payload['models'] as List).cast<String>();
  if (!enabled) return null;
  if (models.isEmpty) throw const FormatException('Local STT requires a model');
  return CustomSttConfig(
    provider: SttProvider.custom,
    language: language,
    model: models.join(','),
    url: '${Env.apiBaseUrl}v1/stt/local-binding/transcribe',
    requestType: SttRequestType.multipartForm,
    audioFieldName: 'file',
    identity: localBindingSttIdentity,
  );
}

/// One authenticated upload per chunk. The backend owns model failover.
class LocalBindingSttProvider implements ISttProvider {
  final CustomSttConfig config;
  final http.Client _client = http.Client();
  final _session = AuthService.instance.captureSessionSnapshot();

  LocalBindingSttProvider(this.config);

  @override
  Future<SttTranscriptionResult> transcribe(Uint8List audioData, {double audioOffsetSeconds = 0}) async {
    final session = _session;
    if (session == null || !AuthService.instance.isSessionSnapshotCurrent(session)) {
      throw StateError('Transcription session expired');
    }
    final request = http.MultipartRequest('POST', Uri.parse(config.effectiveUrl))
      ..headers.addAll(await buildHeaders(
        requireAuthCheck: true,
        url: config.effectiveUrl,
        method: 'POST',
        sessionSnapshot: session,
      ))
      ..fields['language'] = config.effectiveLanguage
      ..files.add(http.MultipartFile.fromBytes('file', audioData, filename: 'audio.wav'));
    final modelCount = config.effectiveModel.split(',').length;
    final response = await (() async {
      final streamed = await _client.send(request);
      return http.Response.fromStream(streamed);
    })()
        .timeout(Duration(seconds: 120 * modelCount + 35));
    if (!AuthService.instance.isSessionSnapshotCurrent(session)) {
      throw StateError('Transcription session expired');
    }
    if (response.statusCode != 200) {
      // Throw so the polling socket retains this audio and exposes buffering.
      throw http.ClientException('Local transcription failed (HTTP ${response.statusCode}): ${response.body}');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final rows = payload['segments'] as List;
    final segments = rows.map((row) {
      final segment = row as Map<String, dynamic>;
      return SttSegment(
        text: segment['text'] as String,
        start: audioOffsetSeconds + (segment['start'] as num).toDouble(),
        end: audioOffsetSeconds + (segment['end'] as num).toDouble(),
        sttProvider: 'local_binding',
      );
    }).toList();
    if (segments.isEmpty) throw const FormatException('Local transcription returned no segments');
    return SttTranscriptionResult(
      segments: segments,
      rawText: payload['text'] as String,
      audioEndSeconds: segments.last.end,
    );
  }

  @override
  void dispose() => _client.close();
}

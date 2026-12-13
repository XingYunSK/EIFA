import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/services.dart';
import 'package:omi/services/wals/wal.dart';
import 'package:omi/services/wals/wal_frame_encoder.dart';
import 'package:omi/services/wals/wal_syncs.dart';
import 'package:omi/utils/debug_log_manager.dart';
import 'package:omi/utils/logger.dart';

// UTERecordMgr.h defines type 1 as mono Opus. The vendor iOS Demo's mono
// decoder and the captured ES100 sample use 40-byte, 20 ms packets at 16 kHz.
// This firmware does not answer the separate encoding-configuration query.
const _monoOpusFileType = 1;
const _packetBytes = 40;
const _walFrameBytes = _packetBytes + 4;
const _sampleRate = 16000;
const _frameSamples = 320;
const _packetsPerSecond = _sampleRate ~/ _frameSamples;

enum Es100DownloadState { waiting, downloading, failed, unsupported }

typedef Es100Download = ({int session, int size, DateTime? started, int seconds, Es100DownloadState state});
typedef Es100Downloads = ({String owner, String device, Map<String, Es100Download> files});
final _downloads = ValueNotifier<Es100Downloads?>(null);
ValueListenable<Es100Downloads?> get es100Downloads => _downloads;

typedef Es100RecordingImport = ({String owner, String device, DateTime at});
final _recordingImports = ValueNotifier<Es100RecordingImport?>(null);
ValueListenable<Es100RecordingImport?> get es100RecordingImports => _recordingImports;

String _lastImportKey(String owner, String device) =>
    'es100.lastRecordingImport.${sha256.convert(utf8.encode(jsonEncode([owner, device])))}';

DateTime? lastEs100RecordingImport(String device) {
  final prefs = SharedPreferencesUtil();
  final owner = prefs.uid;
  if (owner.isEmpty || pairedEs100.value != device) return null;
  final recent = _recordingImports.value;
  if (recent != null && recent.owner == owner && recent.device == device) return recent.at;
  final timestamp = prefs.getInt(_lastImportKey(owner, device));
  return timestamp > 0 ? DateTime.fromMillisecondsSinceEpoch(timestamp) : null;
}

Future<void> _recordImportTime(String owner, String device) async {
  final prefs = SharedPreferencesUtil();
  if (prefs.uid != owner) return;
  final now = DateTime.now();
  _recordingImports.value = (owner: owner, device: device, at: now);
  try {
    if (!await prefs.saveInt(_lastImportKey(owner, device), now.millisecondsSinceEpoch)) {
      Logger.debug('ES100 last recording import time was not saved');
    }
  } catch (error) {
    Logger.debug('ES100 could not save the last recording import time: ${error.runtimeType}');
  }
}

String _recordingKey(String owner, String device, int session, int type, int size) =>
    sha256.convert(utf8.encode(jsonEncode([owner, device, session, type, size]))).toString();

bool _supportedRecording(int type, int size) => type == _monoOpusFileType && size > 0 && size % _packetBytes == 0;

Future<List<Map>> readEs100Files(String id, {required String owner}) async {
  final files = await readEs100Directory(id, owner: owner);
  final docs = await getApplicationDocumentsDirectory();
  final previous = _downloads.value;
  final pending = <String, Es100Download>{};
  for (final row in files) {
    if (row case {'session': final int session, 'type': final int type, 'size': final int size}) {
      final key = _recordingKey(owner, id, session, type, size);
      if (await File('${docs.path}/es100/$key/imported').exists()) continue;
      final started = es100CaptureTime(session);
      final supported = _supportedRecording(type, size);
      final state = supported && started != null
          ? (previous?.owner == owner && previous?.device == id ? previous!.files[key]?.state : null) ??
              Es100DownloadState.waiting
          : Es100DownloadState.unsupported;
      pending[key] = (
        session: session,
        size: size,
        started: started,
        seconds: supported ? (size / _packetBytes / _packetsPerSecond).ceil() : 0,
        state: state,
      );
    }
  }
  if (owner == SharedPreferencesUtil().uid && id == pairedEs100.value) {
    _downloads.value = (owner: owner, device: id, files: pending);
  }
  return files;
}

void _updateDownload(String owner, String device, String key, Es100DownloadState? state) {
  final current = _downloads.value;
  if (current == null || current.owner != owner || current.device != device) return;
  final file = current.files[key];
  if (file == null) return;
  final files = Map<String, Es100Download>.of(current.files);
  if (state == null) {
    files.remove(key);
  } else {
    files[key] = (session: file.session, size: file.size, started: file.started, seconds: file.seconds, state: state);
  }
  _downloads.value = (owner: owner, device: device, files: files);
}

DateTime? es100CaptureTime(int session) {
  // Verified ES100 captures use Unix seconds. Leave implausible IDs for review.
  if (session < 1704067200 || session > DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300) return null;
  return DateTime.fromMillisecondsSinceEpoch(session * 1000);
}

bool _isMono20msOpus(Uint8List packet) {
  // RFC 6716 §3: the TOC describes the channel count, frame duration and
  // packet framing even when no external encoder configuration is available.
  final toc = packet[0];
  if ((toc & 4) != 0) return false;
  final config = toc >> 3;
  final samples = switch (config) {
    < 12 => const [160, 320, 640, 960][config & 3],
    < 16 => (config & 1) == 0 ? 160 : 320,
    _ => 40 << (config & 3),
  };
  final count = switch (toc & 3) {
    0 => 1,
    3 => packet[1] & 63,
    _ => 2,
  };
  return samples * count == _frameSamples;
}

class Es100ImportPaused implements Exception {
  const Es100ImportPaused();
}

/// Imports the verified ES100 mono Opus recording format.
Future<Wal?> importEs100Recording({
  required String owner,
  required String device,
  required int session,
  required int type,
  required int size,
  required DateTime started,
  required void Function(int) progress,
  bool Function()? canContinue,
}) async {
  if (owner.isEmpty || owner != SharedPreferencesUtil().uid) throw StateError('请先登录');
  final syncs = ServiceManager.instance().wal.getSyncs() as WalSyncs;
  final ledger = syncs.phone;
  final generation = ledger.sessionGeneration;
  void checkAccount() {
    if (generation != ledger.sessionGeneration || owner != SharedPreferencesUtil().uid) {
      throw StateError('账号已切换，已停止同步');
    }
  }

  void checkOwner() {
    checkAccount();
    if (canContinue != null && !canContinue()) throw const Es100ImportPaused();
  }

  await ledger.walReady;
  checkOwner();

  if (!_supportedRecording(type, size)) {
    throw const FormatException('手环录音的文件类型或大小不符合 ES100 支持的单声道 Opus 格式');
  }
  final key = _recordingKey(owner, device, session, type, size);
  final docs = await getApplicationDocumentsDirectory();
  final transfer = await Directory('${docs.path}/es100/$key').create(recursive: true);
  final lock = await File('${transfer.path}/lock').open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.exclusive);
    checkOwner();
    final receipt = File('${transfer.path}/imported');
    if (await receipt.exists()) {
      _updateDownload(owner, device, key, null);
      final name = await receipt.readAsString();
      checkOwner();
      for (final wal in await ledger.getAllWals()) {
        if (wal.filePath == name && wal.ownerUid == owner && wal.status == WalStatus.miss) {
          checkOwner();
          return wal;
        }
      }
      return null;
    }
    _updateDownload(owner, device, key, Es100DownloadState.downloading);
    final frames = size ~/ _packetBytes;
    final seconds = started.millisecondsSinceEpoch ~/ 1000;
    final name = 'audio_es100_${key}_opus_${_sampleRate}_1_fs${_frameSamples}_$seconds.bin';
    final target = File('${docs.path}/$name');
    final part = File('${target.path}.part');
    final bytes = frames * _walFrameBytes;
    if (!await ledger.ensureStorageAdmission(bytes: bytes, admittedGeneration: generation)) {
      throw StateError('手机可用空间不足');
    }
    var admitted = false;
    try {
      if (!await target.exists()) {
        final out = await part.open(mode: FileMode.append);
        try {
          final committed = await out.length();
          final whole = committed ~/ _walFrameBytes * _walFrameBytes;
          await out.truncate(whole);
          await out.setPosition(whole);
          var offset = whole ~/ _walFrameBytes * _packetBytes;
          while (offset < size) {
            checkOwner();
            // For a completed recording the vendor requests endIndex=fileSize.
            // Keep requests within the native bridge limit and on packet boundaries.
            const maxRangeBytes = (65536 ~/ _packetBytes) * _packetBytes;
            final end = min(size, offset + maxRangeBytes);
            final data = await es100Channel.invokeMethod<Uint8List>('range', {
              'id': device,
              'session': session,
              'start': offset,
              'end': end,
              'type': type,
            });
            checkOwner();
            if (data == null || data.length != end - offset) throw const FormatException('录音数据长度不一致');
            final packets = [
              for (var i = 0; i < data.length; i += _packetBytes) Uint8List.sublistView(data, i, i + _packetBytes),
            ];
            final invalidPacket = packets.indexWhere((packet) => !_isMono20msOpus(packet));
            if (invalidPacket >= 0) {
              unawaited(DebugLogManager.logEvent('es100_invalid_opus_packet', {
                'session': session,
                'packetIndex': offset ~/ _packetBytes + invalidPacket,
              }));
              throw const FormatException('这段手环录音的音频帧格式不受支持');
            }
            await out.writeFrom(encodeWalFrames(packets));
            await out.flush();
            offset = end;
            progress(offset);
          }
        } finally {
          await out.close();
        }
        if (await part.length() != bytes) throw const FormatException('录音文件不完整');
        await part.rename(target.path);
      }
      checkOwner();
      if (await target.length() != bytes) throw const FormatException('手机录音大小异常');
      final wal = Wal(
          timerStart: seconds,
          codec: BleAudioCodec.opusFS320,
          seconds: (frames + _packetsPerSecond - 1) ~/ _packetsPerSecond,
          totalFrames: frames,
          device: 'es100-$key',
          deviceModel: 'ES100',
          ownerUid: owner,
          filePath: name,
          storage: WalStorage.disk,
          status: WalStatus.miss)
        ..frameSize = _frameSamples;
      await ledger.addExternalWal(wal, admittedGeneration: generation);
      admitted = true;
      if (!await ledger.hasDurableWal(wal, admittedGeneration: generation)) throw StateError('待上传记录尚未保存');
      await receipt.writeAsString(name, flush: true);
      await _recordImportTime(owner, device);
      _updateDownload(owner, device, key, null);
      checkAccount();
      return wal;
    } finally {
      if (!admitted) ledger.releaseStorageAdmission(bytes);
    }
  } on Es100ImportPaused {
    _updateDownload(owner, device, key, Es100DownloadState.waiting);
    rethrow;
  } on FormatException catch (error) {
    unawaited(DebugLogManager.logEvent('es100_import_failed', {'session': session, 'reason': error.message}));
    _updateDownload(owner, device, key, Es100DownloadState.unsupported);
    rethrow;
  } catch (error) {
    unawaited(DebugLogManager.logEvent('es100_import_failed', {
      'session': session,
      'reason': error is PlatformException ? error.code : error.runtimeType.toString(),
    }));
    _updateDownload(owner, device, key, Es100DownloadState.failed);
    rethrow;
  } finally {
    await lock.close();
  }
}

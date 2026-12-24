import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/services/wals/mobile_batch_vad.dart';
import 'package:omi/services/wals/wal.dart';
import 'package:omi/utils/debug_log_manager.dart';
import 'package:omi/utils/logger.dart';

// UTERecordMgr.h defines type 1 as mono Opus: 40-byte, 20 ms packets at 16 kHz.
const es100MonoOpusFileType = 1;
const es100PacketBytes = 40;
const es100WalFrameBytes = es100PacketBytes + 4;
const es100SampleRate = 16000;
const es100FrameSamples = 320;
const es100PacketsPerSecond = es100SampleRate ~/ es100FrameSamples;

/// 5-minute chunks match both the client's 300s upload batch budget and the
/// backend's 300s VAD segment cap while keeping each ES100 file at ~660 KB.
const es100ChunkSeconds = 300;
const es100MaxChunkFrames = es100ChunkSeconds * es100PacketsPerSecond;
const es100MaxChunkWalBytes = es100MaxChunkFrames * es100WalFrameBytes;

/// Conservative on-device Silero VAD pre-filter thresholds:
/// early-exit as soon as 300 ms (15 × 20 ms frames) hit probability >= 0.30.
/// Any error or unavailable model fails open (keeps audio for upload).
const es100VadSpeechProbabilityThreshold = 0.30;
const es100VadMinSpeechFrames = 15;

/// Lookback window used when splitting long ES100 recordings so chunks cut at a
/// natural >=400 ms pause instead of slicing mid-word at the 300 s hard boundary.
const es100SilenceSplitWindowSeconds = 30;
const es100SilenceSplitWindowFrames = es100SilenceSplitWindowSeconds * es100PacketsPerSecond;
const es100SilenceProbThreshold = 0.25;
const es100SilenceMinRunFrames = 20;

final _es100WalFileNamePattern = RegExp(r'^audio_es100_([0-9a-f]{64})_opus_16000_1_fs320_([0-9]+)\.bin$');

typedef Es100VadLoader = Future<MobileBatchVad> Function();

/// Test hook so hermetic unit tests can supply a deterministic fake VAD.
Es100VadLoader es100DefaultVadLoader = SileroMobileBatchVad.load;

String es100WalFileName(String key, int chunkTimerStart) =>
    'audio_es100_${key}_opus_${es100SampleRate}_1_fs${es100FrameSamples}_$chunkTimerStart.bin';

String? extractEs100KeyFromFileName(String? filePath) {
  if (filePath == null || filePath.isEmpty) return null;
  final name = filePath.split('/').last;
  return _es100WalFileNamePattern.firstMatch(name)?.group(1);
}

int es100SecondsForFrames(int frameCount) =>
    frameCount <= 0 ? 0 : (frameCount + es100PacketsPerSecond - 1) ~/ es100PacketsPerSecond;

Wal buildEs100ChunkWal({
  required String key,
  required String ownerUid,
  required int timerStart,
  required int frameCount,
  required String fileName,
  bool noSpeechDetected = false,
  int? syncedAtSeconds,
}) {
  final nowSeconds = syncedAtSeconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return Wal(
    timerStart: timerStart,
    codec: BleAudioCodec.opusFS320,
    seconds: es100SecondsForFrames(frameCount),
    totalFrames: frameCount,
    device: 'es100-$key',
    deviceModel: 'ES100',
    ownerUid: ownerUid,
    filePath: fileName,
    storage: WalStorage.disk,
    status: noSpeechDetected ? WalStatus.synced : WalStatus.miss,
    onDeviceOnly: noSpeechDetected,
    noSpeechDetected: noSpeechDetected,
    syncedAt: noSpeechDetected ? nowSeconds : 0,
    recordingSessionId: 'es100-$key',
  )..frameSize = es100FrameSamples;
}

/// Whether [wal] is an oversized ES100 recording on disk that should be split
/// into 5-minute chunks before upload (including legacy `too_large` refusals).
bool isOversizedEs100Wal(Wal wal) {
  if (wal.deviceModel != 'ES100' || wal.storage != WalStorage.disk) return false;
  if (wal.isSyncing || wal.onDeviceOnly) return false;
  if (extractEs100KeyFromFileName(wal.filePath) == null) return false;
  final eligibleStatus = wal.status == WalStatus.miss ||
      (wal.status == WalStatus.uploadRejected && wal.uploadRejectionReason == WalUploadRejection.tooLarge);
  if (!eligibleStatus) return false;
  return wal.totalFrames > es100MaxChunkFrames || wal.seconds > es100ChunkSeconds;
}

/// Scans a framed ES100 `.bin` file with on-device Silero VAD using a
/// conservative threshold and immediate early-exit once speech is detected.
///
/// Always fails open (`true`) if the model cannot load or inference throws,
/// so audio is never silently discarded due to a local runtime issue.
Future<bool> es100ChunkFileHasSpeech(
  File file, {
  Es100VadLoader? loadVad,
  bool Function()? canContinue,
}) async {
  MobileBatchVad? vad;
  RandomAccessFile? raf;
  try {
    final length = await file.length();
    if (length < es100WalFrameBytes) return false;
    vad = await (loadVad ?? es100DefaultVadLoader)();
    raf = await file.open(mode: FileMode.read);
    const framesPerRead = 250; // ~5 seconds per read (~11 KB)
    final buffer = Uint8List(framesPerRead * es100WalFrameBytes);
    var speechFrames = 0;
    while (true) {
      if (canContinue != null && !canContinue()) return true;
      final read = await raf.readInto(buffer);
      if (read < es100WalFrameBytes) break;
      final header = ByteData.sublistView(buffer, 0, read);
      var offset = 0;
      while (offset + 4 <= read) {
        final frameLen = header.getUint32(offset, Endian.little);
        if (frameLen == 0 || offset + 4 + frameLen > read) break;
        final packet = Uint8List.sublistView(buffer, offset + 4, offset + 4 + frameLen);
        offset += 4 + frameLen;
        final prob = await vad.probability(packet);
        if (prob >= es100VadSpeechProbabilityThreshold) {
          speechFrames++;
          if (speechFrames >= es100VadMinSpeechFrames) {
            return true;
          }
        }
      }
    }
    return false;
  } catch (error) {
    Logger.debug('ES100 on-device VAD failed open: ${error.runtimeType}');
    return true;
  } finally {
    try {
      await raf?.close();
    } catch (_) {}
    try {
      await vad?.close();
    } catch (_) {}
  }
}

/// Searches the trailing [es100SilenceSplitWindowFrames] window before
/// [maxEndFrame] for the longest contiguous silence run (>= 400 ms) and returns
/// its midpoint frame index so chunk splits avoid cutting mid-sentence.
///
/// Falls back to [maxEndFrame] if no sufficient pause is found or if VAD fails.
Future<int> findEs100SilenceSplitFrame({
  required RandomAccessFile source,
  required int startFrame,
  required int maxEndFrame,
  MobileBatchVad? vad,
  Es100VadLoader? loadVad,
}) async {
  if (maxEndFrame <= startFrame + 1) return maxEndFrame;
  final searchStart = max(startFrame + 1, maxEndFrame - es100SilenceSplitWindowFrames);
  final framesToScan = maxEndFrame - searchStart;
  if (framesToScan < es100SilenceMinRunFrames) return maxEndFrame;

  MobileBatchVad? activeVad = vad;
  var ownsVad = false;
  try {
    if (activeVad == null) {
      activeVad = await (loadVad ?? es100DefaultVadLoader)();
      ownsVad = true;
    }
    await source.setPosition(searchStart * es100WalFrameBytes);
    final buffer = Uint8List(framesToScan * es100WalFrameBytes);
    final read = await source.readInto(buffer);
    if (read < es100SilenceMinRunFrames * es100WalFrameBytes) return maxEndFrame;

    final header = ByteData.sublistView(buffer, 0, read);
    var offset = 0;
    var frameIdx = 0;
    var runStart = -1;
    var runLen = 0;
    var bestStart = -1;
    var bestLen = 0;

    while (offset + 4 <= read && frameIdx < framesToScan) {
      final frameLen = header.getUint32(offset, Endian.little);
      if (frameLen == 0 || offset + 4 + frameLen > read) break;
      final packet = Uint8List.sublistView(buffer, offset + 4, offset + 4 + frameLen);
      offset += 4 + frameLen;
      final prob = await activeVad.probability(packet);
      if (prob < es100SilenceProbThreshold) {
        if (runStart < 0) {
          runStart = frameIdx;
          runLen = 1;
        } else {
          runLen++;
        }
        if (runLen > bestLen) {
          bestStart = runStart;
          bestLen = runLen;
        }
      } else {
        runStart = -1;
        runLen = 0;
      }
      frameIdx++;
    }

    // If the entire trailing window is silent, keep the full chunk intact at
    // maxEndFrame instead of pushing a 15s silent tail into the next speech chunk.
    if (bestLen >= framesToScan) {
      return maxEndFrame;
    }
    if (bestLen >= es100SilenceMinRunFrames && bestStart >= 0) {
      final midpoint = searchStart + bestStart + (bestLen ~/ 2);
      if (midpoint > startFrame && midpoint <= maxEndFrame) {
        return midpoint;
      }
    }
    return maxEndFrame;
  } catch (error) {
    Logger.debug('ES100 silence split lookup failed open: ${error.runtimeType}');
    return maxEndFrame;
  } finally {
    if (ownsVad && activeVad != null) {
      try {
        await activeVad.close();
      } catch (_) {}
    }
  }
}

/// Copies [frameCount] framed ES100 records starting at [startFrame] from
/// [source] into [target] via an atomic `.part` rename.
Future<void> copyEs100FrameRange({
  required RandomAccessFile source,
  required File target,
  required int startFrame,
  required int frameCount,
}) async {
  final part = File('${target.path}.part');
  await source.setPosition(startFrame * es100WalFrameBytes);
  final out = await part.open(mode: FileMode.write);
  try {
    var remainingBytes = frameCount * es100WalFrameBytes;
    final buffer = Uint8List(min(remainingBytes, 256 * es100WalFrameBytes));
    while (remainingBytes > 0) {
      final toRead = min(remainingBytes, buffer.length);
      final read = await source.readInto(buffer, 0, toRead);
      if (read <= 0) {
        throw const FormatException('Unexpected EOF while splitting ES100 WAL');
      }
      await out.writeFrom(buffer, 0, read);
      remainingBytes -= read;
    }
    await out.flush();
  } finally {
    await out.close();
  }
  await part.rename(target.path);
}

/// Validates that [file] contains a valid sequence of 44-byte framed ES100
/// Opus packets and returns its frame count, or `null` if invalid.
Future<int?> validateEs100FramedFile(File file) async {
  if (!await file.exists()) return null;
  final length = await file.length();
  if (length <= 0 || length % es100WalFrameBytes != 0) return null;
  final raf = await file.open(mode: FileMode.read);
  try {
    final header = Uint8List(4);
    final read = await raf.readInto(header);
    if (read != 4) return null;
    final firstLen = ByteData.sublistView(header).getUint32(0, Endian.little);
    if (firstLen != es100PacketBytes) return null;
  } finally {
    await raf.close();
  }
  return length ~/ es100WalFrameBytes;
}

/// Parses an ES100 `imported` receipt file, supporting both the new JSON array
/// format (`["chunk1.bin", ...]`) and the legacy single-filename format.
List<String> parseEs100ImportedReceipt(String content) {
  final trimmed = content.trim();
  if (trimmed.isEmpty) return const [];
  if (trimmed.startsWith('[')) {
    // Simple JSON array of strings without importing dart:convert here.
    final matches = RegExp(r'"([^"]+)"').allMatches(trimmed);
    return [for (final m in matches) m.group(1)!];
  }
  return [trimmed];
}

void logEs100ChunkSilenceSkipped({
  required String source,
  required int chunkIndex,
  required int seconds,
  int? session,
}) {
  DebugLogManager.logEvent('es100_chunk_silence_skipped', {
    'source': source,
    'chunkIndex': chunkIndex,
    'seconds': seconds,
    if (session != null) 'session': session,
  });
}

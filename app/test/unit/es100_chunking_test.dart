import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/services/es100/es100_chunking.dart';
import 'package:omi/services/wals/local_wal_sync.dart';
import 'package:omi/services/wals/mobile_batch_vad.dart';
import 'package:omi/services/wals/sync_rate_limiter.dart';
import 'package:omi/services/wals/sync_upload_gate.dart';
import 'package:omi/services/wals/wal.dart';
import 'package:omi/services/wals/wal_frame_encoder.dart';
import 'package:omi/services/wals/wal_interfaces.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVad implements MobileBatchVad {
  _FakeVad(this.probForPacket);

  final double Function(List<int> opus, int callIndex) probForPacket;
  int calls = 0;
  bool closed = false;

  @override
  Future<double> probability(List<int> opus) async {
    final p = probForPacket(opus, calls);
    calls++;
    return p;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _ThrowingVad implements MobileBatchVad {
  bool closed = false;

  @override
  Future<double> probability(List<int> opus) async {
    throw StateError('onnx runtime failure');
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _NoopWalListener implements IWalSyncListener {
  @override
  void onWalSynced(Wal wal, {ServerConversation? conversation}) {}

  @override
  void onWalUpdated() {}
}

Uint8List _makeEs100FramedBytes(int frameCount, {int markerByte = 0x08}) {
  final frames = List<Uint8List>.generate(frameCount, (_) {
    final packet = Uint8List(es100PacketBytes);
    packet[0] = markerByte;
    return packet;
  });
  return encodeWalFrames(frames);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleKey = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  tearDown(() {
    es100DefaultVadLoader = SileroMobileBatchVad.load;
  });

  group('es100_chunking primitives', () {
    test('extractEs100KeyFromFileName matches canonical ES100 WAL filenames', () {
      final name = es100WalFileName(sampleKey, 1766061900);
      expect(name, 'audio_es100_${sampleKey}_opus_16000_1_fs320_1766061900.bin');
      expect(extractEs100KeyFromFileName(name), sampleKey);
      expect(extractEs100KeyFromFileName('/tmp/docs/$name'), sampleKey);
      expect(extractEs100KeyFromFileName('audio_omi_opus_16000_1_fs160_1766061900.bin'), isNull);
    });

    test('parseEs100ImportedReceipt handles both JSON array and legacy single filename', () {
      expect(parseEs100ImportedReceipt('a.bin\n'), ['a.bin']);
      expect(parseEs100ImportedReceipt('["a.bin","b.bin"]'), ['a.bin', 'b.bin']);
      expect(parseEs100ImportedReceipt('[]'), isEmpty);
      expect(parseEs100ImportedReceipt(''), isEmpty);
    });

    test('es100ChunkFileHasSpeech early-exits once speech threshold is met', () async {
      final dir = await Directory.systemTemp.createTemp('es100_vad_speech_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/chunk.bin');
      await file.writeAsBytes(_makeEs100FramedBytes(100));

      late _FakeVad vad;
      final hasSpeech = await es100ChunkFileHasSpeech(
        file,
        loadVad: () async {
          vad = _FakeVad((_, __) => 0.85);
          return vad;
        },
      );

      expect(hasSpeech, isTrue);
      expect(vad.calls, es100VadMinSpeechFrames);
      expect(vad.closed, isTrue);
    });

    test('es100ChunkFileHasSpeech returns false for pure silence', () async {
      final dir = await Directory.systemTemp.createTemp('es100_vad_silence_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/chunk.bin');
      await file.writeAsBytes(_makeEs100FramedBytes(60));

      late _FakeVad vad;
      final hasSpeech = await es100ChunkFileHasSpeech(
        file,
        loadVad: () async {
          vad = _FakeVad((_, __) => 0.05);
          return vad;
        },
      );

      expect(hasSpeech, isFalse);
      expect(vad.calls, 60);
      expect(vad.closed, isTrue);
    });

    test('es100ChunkFileHasSpeech fails open when VAD load or inference throws', () async {
      final dir = await Directory.systemTemp.createTemp('es100_vad_failopen_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/chunk.bin');
      await file.writeAsBytes(_makeEs100FramedBytes(40));

      expect(
        await es100ChunkFileHasSpeech(file, loadVad: () async => throw StateError('missing model')),
        isTrue,
      );

      late _ThrowingVad throwingVad;
      expect(
        await es100ChunkFileHasSpeech(file, loadVad: () async {
          throwingVad = _ThrowingVad();
          return throwingVad;
        }),
        isTrue,
      );
      expect(throwingVad.closed, isTrue);
    });

    test('isOversizedEs100Wal matches too_large and miss ES100 WALs over 5 minutes only', () {
      final name = es100WalFileName(sampleKey, 1766061900);
      final tooLarge = buildEs100ChunkWal(
        key: sampleKey,
        ownerUid: 'u1',
        timerStart: 1766061900,
        frameCount: es100MaxChunkFrames + 100,
        fileName: name,
      )..markUploadRejected(reasonCode: WalUploadRejection.tooLarge, statusCode: 413, nowSeconds: 1766062000);
      expect(isOversizedEs100Wal(tooLarge), isTrue);

      final shortWal = buildEs100ChunkWal(
        key: sampleKey,
        ownerUid: 'u1',
        timerStart: 1766061900,
        frameCount: es100MaxChunkFrames,
        fileName: name,
      );
      expect(isOversizedEs100Wal(shortWal), isFalse);

      final otherRefusal = buildEs100ChunkWal(
        key: sampleKey,
        ownerUid: 'u1',
        timerStart: 1766061900,
        frameCount: es100MaxChunkFrames + 100,
        fileName: name,
      )..markUploadRejected(reasonCode: WalUploadRejection.invalidCaptureTime, statusCode: 400, nowSeconds: 1766062000);
      expect(isOversizedEs100Wal(otherRefusal), isFalse);
    });
  });

  group('LocalWalSyncImpl oversized ES100 auto-split', () {
    late Directory docsDir;

    setUp(() async {
      docsDir = await Directory.systemTemp.createTemp('es100_split_docs_');
      SharedPreferences.setMockInitialValues({'uid': 'owner-1'});
      await SharedPreferencesUtil.init();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => docsDir.path,
      );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (await docsDir.exists()) {
        await docsDir.delete(recursive: true);
      }
    });

    test('splits a 650s too_large ES100 WAL into 5-min chunks and preserves pure-silence chunks locally with tag', () async {
      // 650s = 32,500 frames => 3 chunks:
      // chunk 0: 15,000 frames (300s) -> marker 0x10 (speech -> uploaded)
      // chunk 1: 15,000 frames (300s) -> marker 0x00 (silence -> kept on phone & tagged, NOT uploaded)
      // chunk 2:  2,500 frames ( 50s) -> marker 0x10 (speech -> uploaded)
      final bytes = BytesBuilder(copy: false)
        ..add(_makeEs100FramedBytes(es100MaxChunkFrames, markerByte: 0x10))
        ..add(_makeEs100FramedBytes(es100MaxChunkFrames, markerByte: 0x00))
        ..add(_makeEs100FramedBytes(2500, markerByte: 0x10));

      const baseStart = 1766061900;
      final originalName = es100WalFileName(sampleKey, baseStart);
      final originalFile = File('${docsDir.path}/$originalName');
      await originalFile.writeAsBytes(bytes.takeBytes());

      es100DefaultVadLoader = () async => _FakeVad((packet, _) => packet[0] == 0x10 ? 0.9 : 0.02);

      final uploadedFileNames = <String>[];
      final sync = LocalWalSyncImpl(
        _NoopWalListener(),
        loadWals: () async => [],
        persistWals: (_) async {},
        freeDiskBytes: () async => 5 * 1024 * 1024 * 1024,
        uploadGate: SyncUploadGate(
          limiter: SyncRateLimiter.instance,
          fairUseStatusLoader: () async => null,
          uploader: (
            files, {
            onUploadProgress,
            conversationId,
            captureEvidence,
            recordingSessionId,
            audioStartSeconds,
            audioEndSeconds,
            claimLiveCapture = false,
            geolocation,
          }) async {
            uploadedFileNames.addAll(files.map((f) => f.uri.pathSegments.last));
            return UploadFilesResult.done(SyncLocalFilesResponse(newConversationIds: [], updatedConversationIds: []));
          },
        ),
      );
      addTearDown(sync.stop);
      sync.start();
      await sync.walReady;

      final oversized = Wal(
        timerStart: baseStart,
        codec: BleAudioCodec.opusFS320,
        seconds: 650,
        totalFrames: 32500,
        device: 'es100-$sampleKey',
        deviceModel: 'ES100',
        ownerUid: 'owner-1',
        filePath: originalName,
        storage: WalStorage.disk,
        status: WalStatus.miss,
      )
        ..frameSize = es100FrameSamples
        ..markUploadRejected(
          reasonCode: WalUploadRejection.tooLarge,
          statusCode: 413,
          nowSeconds: baseStart + 1000,
        );

      await sync.addExternalWal(oversized, admittedGeneration: sync.sessionGeneration);
      await sync.syncAll();

      final wals = List<Wal>.of(await sync.getAllWals())..sort((a, b) => a.timerStart.compareTo(b.timerStart));
      // All 3 chunks are preserved (zero audio lost); chunk 1 is tagged noSpeechDetected and not uploaded.
      expect(wals.length, 3);
      expect(wals[0].timerStart, baseStart);
      expect(wals[0].seconds, 300);
      expect(wals[0].totalFrames, es100MaxChunkFrames);
      expect(wals[0].recordingSessionId, 'es100-$sampleKey');
      expect(wals[0].uploadRejectionReason, isNull);
      expect(wals[0].noSpeechDetected, isFalse);
      expect(wals[0].status, WalStatus.synced);

      expect(wals[1].timerStart, baseStart + 300);
      expect(wals[1].seconds, 300);
      expect(wals[1].totalFrames, es100MaxChunkFrames);
      expect(wals[1].noSpeechDetected, isTrue);
      expect(wals[1].onDeviceOnly, isTrue);
      expect(wals[1].status, WalStatus.synced);

      expect(wals[2].timerStart, baseStart + 600);
      expect(wals[2].seconds, 50);
      expect(wals[2].totalFrames, 2500);
      expect(wals[2].recordingSessionId, 'es100-$sampleKey');
      expect(wals[2].noSpeechDetected, isFalse);
      expect(wals[2].status, WalStatus.synced);

      // Only speech chunks (0 and 2) were uploaded; silent chunk 1 was NOT uploaded.
      final silentChunkName = es100WalFileName(sampleKey, baseStart + 300);
      expect(uploadedFileNames, contains(originalName));
      expect(uploadedFileNames, contains(es100WalFileName(sampleKey, baseStart + 600)));
      expect(uploadedFileNames, isNot(contains(silentChunkName)));

      // Silent chunk 1 audio file MUST remain intact on disk for user playback.
      final silentFile = File('${docsDir.path}/$silentChunkName');
      expect(await silentFile.exists(), isTrue);
      expect(await silentFile.length(), es100MaxChunkFrames * es100WalFrameBytes);

      // Chunk 0 file on disk was atomically truncated to 300s.
      expect(await originalFile.length(), es100MaxChunkFrames * es100WalFrameBytes);
    });

    test('findEs100SilenceSplitFrame picks midpoint of longest >=400ms pause and falls back safely', () async {
      final dir = await Directory.systemTemp.createTemp('es100_silence_split_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/long.bin');
      const total = 2000;
      await file.writeAsBytes(_makeEs100FramedBytes(total));
      final raf = await file.open(mode: FileMode.read);
      addTearDown(() => raf.close());

      // Search window is [total - 1500 .. total) == [500 .. 2000).
      // Place a 40-frame silence run at relative index [300 .. 340) -> absolute [800 .. 840), midpoint 820.
      final pauseVad = _FakeVad((_, idx) => (idx >= 300 && idx < 340) ? 0.05 : 0.85);
      final split = await findEs100SilenceSplitFrame(
        source: raf,
        startFrame: 0,
        maxEndFrame: total,
        vad: pauseVad,
      );
      expect(split, 820);

      // Continuous speech falls back to maxEndFrame.
      final speechVad = _FakeVad((_, __) => 0.9);
      final fallback = await findEs100SilenceSplitFrame(
        source: raf,
        startFrame: 0,
        maxEndFrame: total,
        vad: speechVad,
      );
      expect(fallback, total);

      // Throwing VAD falls back to maxEndFrame.
      final errorFallback = await findEs100SilenceSplitFrame(
        source: raf,
        startFrame: 0,
        maxEndFrame: total,
        vad: _ThrowingVad(),
      );
      expect(errorFallback, total);
    });
  });
}

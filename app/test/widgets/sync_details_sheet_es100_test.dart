import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart' show BleAudioCodec;
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/models/sync_state.dart';
import 'package:omi/pages/conversations/widgets/sync_details_sheet.dart';
import 'package:omi/providers/device_provider.dart';
import 'package:omi/providers/sync_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/wals/wal.dart';
import 'package:omi/services/wals/wal_derived_sync_views.dart';

class _FakeSync extends ChangeNotifier with WalDerivedSyncViews implements SyncProvider {
  _FakeSync(this.wals);

  final List<Wal> wals;

  @override
  SyncState get syncState => const SyncState();
  @override
  List<Wal> get allWals => wals;
  @override
  ({int processed, int total}) get offlineServerProcessingCounts => (processed: 0, total: 0);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DisconnectedOmiDevice extends ChangeNotifier implements DeviceProvider {
  @override
  bool get isConnected => false;
  @override
  String get currentFirmwareVersion => 'Unknown';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  tearDown(() {
    setEs100TestState(linkState: Es100LinkState.unknown, firmware: null);
  });

  test('Wal persists lastSyncFailureReason and clears it on manual retry', () {
    final wal = Wal(
      timerStart: 1797919857,
      codec: BleAudioCodec.opusFS320,
      seconds: 300,
      status: WalStatus.miss,
      storage: WalStorage.disk,
      retryCount: walMaxAutoRetries,
      lastSyncFailureReason: 'stt_empty_unexpected',
    );
    final fpWithReason = wal.persistentFingerprint;
    final json = wal.toJson();
    expect(json['last_sync_failure_reason'], 'stt_empty_unexpected');

    final restored = Wal.fromJson(json);
    expect(restored.lastSyncFailureReason, 'stt_empty_unexpected');
    expect(restored.persistentFingerprint, fpWithReason);

    restored.prepareManualRetry();
    expect(restored.lastSyncFailureReason, isNull);
    expect(restored.retryCount, 0);
    expect(restored.toJson().containsKey('last_sync_failure_reason'), isFalse);
    expect(restored.persistentFingerprint, isNot(fpWithReason));
  });

  testWidgets('SyncDetailsSheet reflects ES100 connection state and firmware when Omi device is disconnected',
      (tester) async {
    setEs100TestState(
      paired: 'es100-band-1',
      linkState: Es100LinkState.connected,
      firmware: 'v2.4.1',
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SyncDetailsSheet(
            sync: _FakeSync(const []),
            device: _DisconnectedOmiDevice(),
            onHowSyncingWorks: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('v2.4.1'), findsOneWidget);
    expect(find.text('Disconnected'), findsNothing);
    expect(find.text('Unknown'), findsNothing);
  });
}

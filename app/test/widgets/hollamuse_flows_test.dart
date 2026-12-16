import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:omi/services/hollamuse_session.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/es100/device_page.dart';
import 'package:omi/pages/home/home_deep_links.dart';
import 'package:omi/pages/onboarding/hollamuse_login.dart';
import 'package:omi/pages/workshop/workshop_api.dart';
import 'package:omi/pages/workshop/workshop_library.dart';
import 'package:omi/providers/home_provider.dart';
import 'package:omi/providers/sync_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/platform/platform_manager.dart';

class _TestEnvFields implements EnvFields {
  @override
  String? get posthogApiKey => null;
  @override
  String? get apiBaseUrl => '';
  @override
  String? get intercomAppId => null;
  @override
  String? get intercomIOSApiKey => null;
  @override
  String? get intercomAndroidApiKey => null;
  @override
  String? get googleClientId => null;
  @override
  String? get googleClientSecret => null;
  @override
  bool? get useWebAuth => false;
  @override
  bool? get useAuthCustomToken => false;
}

class _StubSyncProvider extends ChangeNotifier implements SyncProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWorkshopApi extends WorkshopApi {
  _FakeWorkshopApi() : super('user-1');

  Map<String, dynamic> stored = {
    'enabled': false,
    'auto_cover': false,
    'generate_time': '08:00',
    'instructions': 'Initial prompt',
  };

  @override
  Future<WorkshopJson> settings() async => {'settings': Map<String, dynamic>.from(stored)};

  @override
  Future<WorkshopJson> saveSettings(WorkshopJson settings) async {
    stored = Map<String, dynamic>.from(settings);
    return Map<String, dynamic>.from(stored);
  }
}

Widget _app(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    theme: buildOmiTheme(brightness: Brightness.dark),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  setUpAll(() {
    PlatformManager.initializeForLocalHarness();
    try {
      Env.init(_TestEnvFields());
    } catch (_) {}
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SharedPreferencesUtil.init();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      es100Channel,
      null,
    );
  });

  group('R1.4 Home tab sync & ES100 bridge state', () {
    testWidgets('openHomeDeepLink invokes selectTodayTab for action-items and conversations', (tester) async {
      final home = HomeProvider();
      addTearDown(home.dispose);
      var todayCallbacks = 0;
      home.onSelectTodayTab = () => todayCallbacks++;

      late BuildContext captured;
      await tester.pumpWidget(
        ChangeNotifierProvider<HomeProvider>.value(
          value: home,
          child: _app(
            Scaffold(
              body: Builder(
                builder: (context) {
                  captured = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );

      final openedTasks = await openHomeDeepLink(
        captured,
        const HomeDeepLink('action-items'),
        openSettings: () async {},
      );
      expect(openedTasks, isTrue);
      expect(todayCallbacks, 1);
      expect(home.selectedIndex, HomeProvider.tasksTab);

      final openedToday = await openHomeDeepLink(
        captured,
        const HomeDeepLink('conversations'),
        openSettings: () async {},
      );
      expect(openedToday, isTrue);
      expect(todayCallbacks, 2);
      expect(home.selectedIndex, HomeProvider.homeTab);
    });

    test('loadPairedEs100 populates pairedEs100 and es100LinkState when ES100 is paired and connected', () async {
      SharedPreferences.setMockInitialValues({
        es100PairedDeviceKey: 'es100-band-1',
        'es100.owner.es100-band-1': 'user-1',
        'uid': 'user-1',
      });
      await SharedPreferencesUtil.init();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        es100Channel,
        (call) async {
          if (call.method == 'current') return {'connected': true, 'id': 'es100-band-1'};
          if (call.method == 'battery') return 85;
          return null;
        },
      );

      await loadPairedEs100();
      expect(pairedEs100.value, 'es100-band-1');
      expect(es100LinkState.value, Es100LinkState.connected);
    });
  });

  testWidgets('China login starts with SMS, switches to password and requires consent', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final center = HollaMuseSession(client: MockClient((request) async {
      expect(request.url.path, '/api/auth/policy');
      return http.Response('{"terms_version":"v1"}', 200, headers: {'content-type': 'application/json'});
    }));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: HollaMuseLogin(onSignIn: () {}, session: center))));
    await tester.pumpAndSettle();
    expect(find.text('SMS'), findsOneWidget);
    expect(find.byType(OmiCheckboxRow), findsOneWidget);
    await tester.tap(find.text('Password'));
    await tester.pump();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(tester.widget<TextField>(find.byType(TextField).last).obscureText, isTrue);
    expect(tester.widget<OmiButton>(find.byType(OmiButton).last).onPressed, isNull);
  });

  group('R2.4 WorkshopSettingsPage PopScope dirty guard & OmiSettingsRow', () {
    testWidgets('prompts before discarding dirty changes and uses OmiSettingsRow without SwitchListTile',
        (tester) async {
      final api = _FakeWorkshopApi();
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => WorkshopSettingsPage(api: api)),
                ),
                child: const Text('open-workshop-settings'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open-workshop-settings'));
      await tester.pumpAndSettle();

      expect(find.byType(WorkshopSettingsPage), findsOneWidget);
      expect(find.byType(OmiSettingsRow), findsNWidgets(2));
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // Edit instructions so _isDirty becomes true.
      await tester.enterText(find.byType(TextField), 'Updated instructions');
      await tester.pumpAndSettle();

      // Back navigation must trigger confirmDiscardChanges dialog instead of popping immediately.
      await tester.tap(find.byType(OmiBackButton));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(tester.element(find.byType(WorkshopSettingsPage)));
      expect(find.text(l10n.discardChangesTitle), findsOneWidget);

      // Keeping editing keeps WorkshopSettingsPage mounted.
      await tester.tap(find.text(l10n.keepEditing));
      await tester.pumpAndSettle();
      expect(find.byType(WorkshopSettingsPage), findsOneWidget);

      // Choosing Discard pops the page.
      await tester.tap(find.byType(OmiBackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.discard));
      await tester.pumpAndSettle();
      expect(find.byType(WorkshopSettingsPage), findsNothing);
    });
  });

  group('R3.2 Cupertino picker sheets & Es100DevicePage.editScreenDuration', () {
    testWidgets('showHm*PickerSheet helpers render CupertinoPicker/CupertinoDatePicker inside OmiSheetScaffold',
        (tester) async {
      DateTime? pickedDate;
      TimeOfDay? pickedTime;
      DateTime? pickedDateTime;
      int? pickedOption;

      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      pickedDate = await showHmDatePickerSheet(
                        context,
                        title: 'Pick Date',
                        initialDate: DateTime(2026, 12, 10),
                        minimumDate: DateTime(2026, 12, 1),
                        maximumDate: DateTime(2026, 12, 31),
                      );
                    },
                    child: const Text('date'),
                  ),
                  TextButton(
                    onPressed: () async {
                      pickedTime = await showHmTimePickerSheet(
                        context,
                        title: 'Pick Time',
                        initialTime: const TimeOfDay(hour: 9, minute: 30),
                        use24HourFormat: true,
                      );
                    },
                    child: const Text('time'),
                  ),
                  TextButton(
                    onPressed: () async {
                      pickedDateTime = await showHmDateTimePickerSheet(
                        context,
                        title: 'Pick DateTime',
                        initialDateTime: DateTime(2026, 12, 10, 9, 30),
                      );
                    },
                    child: const Text('datetime'),
                  ),
                  TextButton(
                    onPressed: () async {
                      pickedOption = await showHmOptionPickerSheet<int>(
                        context,
                        title: 'Pick Option',
                        options: const [5, 10, 15],
                        initialValue: 10,
                        labelBuilder: (v) => '${v}s',
                      );
                    },
                    child: const Text('option'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('date'));
      await tester.pumpAndSettle();
      expect(find.byType(OmiSheetScaffold), findsOneWidget);
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      expect(find.byType(DatePickerDialog), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(pickedDate, DateTime(2026, 12, 10));

      await tester.tap(find.text('time'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      expect(find.byType(TimePickerDialog), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(pickedTime, const TimeOfDay(hour: 9, minute: 30));

      await tester.tap(find.text('datetime'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoDatePicker), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(pickedDateTime, DateTime(2026, 12, 10, 9, 30));

      await tester.tap(find.text('option'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoPicker), findsOneWidget);
      expect(find.byType(SimpleDialog), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(pickedOption, 10);
    });

    testWidgets('Es100DevicePage.editScreenDuration opens CupertinoPicker inside showOmiSheet instead of SimpleDialog',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        es100PairedDeviceKey: 'es100-1',
        'es100.owner.es100-1': 'user-1',
        'uid': 'user-1',
      });
      await SharedPreferencesUtil.init();

      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        es100Channel,
        (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'current':
              return {'connected': true, 'id': 'es100-1', 'name': 'ES100'};
            case 'battery':
              return 82;
            case 'incomingCalls':
              return true;
            case 'notificationTypes':
              return {'sms': true, 'other': false};
            case 'alarms':
              return <int>[];
            case 'screenDuration':
              return 10;
            case 'screenDurationOptions':
              return <int>[5, 10, 15, 30];
            case 'storage':
              return {'total': 1024, 'free': 512};
            case 'doNotDisturb':
              return {'enabled': false};
            default:
              return null;
          }
        },
      );

      final sync = _StubSyncProvider();
      addTearDown(sync.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<SyncProvider>.value(
          value: sync,
          child: _app(const Es100DevicePage(deviceId: 'es100-1')),
        ),
      );
      await tester.pumpAndSettle();

      final dynamic state = tester.state(find.byType(Es100DevicePage));
      unawaited(state.editScreenDuration() as Future<void>);
      await tester.pumpAndSettle();

      expect(find.byType(OmiSheetScaffold), findsOneWidget);
      expect(find.byType(CupertinoPicker), findsOneWidget);
      expect(find.byType(SimpleDialog), findsNothing);
      expect(calls, containsAll(['screenDuration', 'screenDurationOptions']));

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoPicker), findsNothing);
    });
  });
}

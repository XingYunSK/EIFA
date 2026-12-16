import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'package:omi/app_globals.dart';
import 'package:omi/backend/http/api/chat_sessions.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/message.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/action_items/widgets/action_item_form_sheet.dart';
import 'package:omi/pages/chat/chat_route.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/es100/device_page.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/home_deep_links.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/providers/capture_provider.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/device_provider.dart';
import 'package:omi/providers/home_provider.dart';
import 'package:omi/providers/integration_provider.dart';
import 'package:omi/providers/memories_provider.dart';
import 'package:omi/providers/message_provider.dart';
import 'package:omi/providers/sync_provider.dart';
import 'package:omi/providers/usage_provider.dart';
import 'package:omi/providers/voice_recorder_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/quick_actions_service.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/enums.dart';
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

class _StubDeviceProvider extends ChangeNotifier implements DeviceProvider {
  _StubDeviceProvider({this.connected = false, this.remembered = false});

  final bool connected;
  final bool remembered;
  int initiateCalls = 0;

  @override
  bool get isConnected => connected;

  @override
  bool get hasRememberedDevice => remembered;

  @override
  Future<void> initiateConnection(String source, {bool boundDeviceOnly = false}) async {
    initiateCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCaptureProvider extends ChangeNotifier implements CaptureProvider {
  _StubCaptureProvider({this.state = RecordingState.stop});

  final RecordingState state;

  @override
  RecordingState get recordingState => state;

  @override
  String? get liveCaptureSource => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSyncProvider extends ChangeNotifier implements SyncProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubMessageProvider extends MessageProvider {
  _StubMessageProvider() : super(sessionsApi: ChatSessionsApi(baseUrl: 'https://example.invalid/'));

  @override
  Future<void> fetchChatApps() async {}

  @override
  Future<void> refreshMessages({bool dropdownSelected = false}) async {}
}

Widget _host({
  required Widget home,
  GlobalKey<NavigatorState>? navigatorKey,
  HomeProvider? homeProvider,
  DeviceProvider? deviceProvider,
  CaptureProvider? captureProvider,
  MessageProvider? messageProvider,
  SyncProvider? syncProvider,
  ActionItemsProvider? actionItemsProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<HomeProvider>.value(value: homeProvider ?? HomeProvider()),
      ChangeNotifierProvider<DeviceProvider>.value(value: deviceProvider ?? _StubDeviceProvider()),
      ChangeNotifierProvider<CaptureProvider>.value(value: captureProvider ?? _StubCaptureProvider()),
      ChangeNotifierProvider<MessageProvider>.value(value: messageProvider ?? _StubMessageProvider()),
      ChangeNotifierProvider<SyncProvider>.value(value: syncProvider ?? _StubSyncProvider()),
      ChangeNotifierProvider<ActionItemsProvider>.value(value: actionItemsProvider ?? ActionItemsProvider()),
      ChangeNotifierProvider<AppProvider>(create: (_) => AppProvider()),
      ChangeNotifierProvider<ConnectivityProvider>(create: (_) => ConnectivityProvider()),
      ChangeNotifierProvider<VoiceRecorderProvider>(create: (_) => VoiceRecorderProvider()),
      ChangeNotifierProvider<ConversationProvider>(create: (_) => ConversationProvider(isSignedIn: () => false)),
      ChangeNotifierProvider<MemoriesProvider>(create: (_) => MemoriesProvider()),
      ChangeNotifierProvider<UsageProvider>(create: (_) => UsageProvider()),
      ChangeNotifierProvider<IntegrationProvider>(
        create: (_) => IntegrationProvider(
          fetchStatus: (_) async => null,
          saveStatus: (_, __) async => false,
          deleteStatus: (_) async => false,
          persistPref: (_, __) async {},
        ),
      ),
    ],
    child: MaterialApp(
      navigatorKey: navigatorKey,
      theme: buildOmiTheme(brightness: Brightness.dark).copyWith(platform: TargetPlatform.iOS),
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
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
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    await loadPairedEs100();
    QuickActionsService.instance.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      es100Channel,
      (call) async {
        switch (call.method) {
          case 'current':
            return {'connected': true, 'id': 'es100-1', 'name': 'ES100'};
          case 'battery':
            return 85;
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
  });

  tearDown(() async {
    QuickActionsService.instance.reset();
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    await loadPairedEs100();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(es100Channel, null);
  });

  Future<void> runIosTest(Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  group('R1.4 QuickActionsService iOS guard, ES100 detection & routing, and Add Task', () {
    testWidgets(
        'standalone Chat tab active: ask_omi and voice_mode trigger callbacks without stacking ChatSheetRoute',
        (tester) => runIosTest(() async {
              final home = HomeProvider()..isStandaloneChatTabActive = true;
              var focusCalls = 0;
              var voiceCalls = 0;
              home.onFocusStandaloneChatInput = () => focusCalls++;
              home.onActivateStandaloneChatVoice = () => voiceCalls++;
              addTearDown(home.dispose);

              await tester.pumpWidget(
                _host(
                  navigatorKey: globalNavigatorKey,
                  homeProvider: home,
                  home: const Scaffold(body: Text('Chat Tab Root')),
                ),
              );
              await tester.pump();

              await QuickActionsService.instance.handleShortcutForTest('ask_omi');
              await tester.pump();
              expect(focusCalls, 1);
              expect(voiceCalls, 0);
              expect(globalNavigatorKey.currentState?.canPop(), isFalse);
              expect(find.byType(ChatPage), findsNothing);

              await QuickActionsService.instance.handleShortcutForTest('voice_mode');
              await tester.pump();
              expect(focusCalls, 1);
              expect(voiceCalls, 1);
              expect(globalNavigatorKey.currentState?.canPop(), isFalse);
              expect(find.byType(ChatPage), findsNothing);
            }));

    testWidgets(
        'connected ES100 with remembered Omi device exposes device_settings and routes to Es100DevicePage',
        (tester) => runIosTest(() async {
              SharedPreferences.setMockInitialValues({
                es100PairedDeviceKey: 'es100-1',
                'es100.owner.es100-1': 'user-1',
                'uid': 'user-1',
              });
              await SharedPreferencesUtil.init();
              await loadPairedEs100();
              final device = _StubDeviceProvider(connected: false, remembered: true);
              final capture = _StubCaptureProvider(state: RecordingState.stop);
              addTearDown(device.dispose);
              addTearDown(capture.dispose);

              late BuildContext captured;
              await tester.pumpWidget(
                _host(
                  navigatorKey: globalNavigatorKey,
                  deviceProvider: device,
                  captureProvider: capture,
                  home: Scaffold(
                    body: Builder(
                      builder: (context) {
                        captured = context;
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                ),
              );
              await tester.pump();

              final shortcuts = QuickActionsService.instance.computeShortcutsForTest(captured);
              expect(shortcuts.any((s) => s.type == 'device_settings'), isTrue);
              expect(shortcuts.any((s) => s.type == 'connect_device'), isFalse);

              await QuickActionsService.instance.handleShortcutForTest('device_settings');
              await tester.pumpAndSettle();

              expect(find.byType(Es100DevicePage), findsOneWidget);
              expect(device.initiateCalls, 0);
            }));

    testWidgets(
        'add_task calls selectTodayTab(innerIndex: HomeProvider.tasksTab) and opens ActionItemFormSheet',
        (tester) => runIosTest(() async {
              final home = HomeProvider();
              var selectTodayCalls = 0;
              home.onSelectTodayTab = () => selectTodayCalls++;
              addTearDown(home.dispose);

              await tester.pumpWidget(
                _host(
                  navigatorKey: globalNavigatorKey,
                  homeProvider: home,
                  home: const Scaffold(body: Text('Root')),
                ),
              );
              await tester.pump();

              await QuickActionsService.instance.handleShortcutForTest('add_task');
              await tester.pumpAndSettle();

              expect(selectTodayCalls, 1);
              expect(home.selectedIndex, HomeProvider.tasksTab);
              expect(find.byType(ActionItemFormSheet), findsOneWidget);
            }));
  });

  group('R1.4 openHomeDeepLink /settings/device on iOS', () {
    testWidgets(
        'routes to Es100DevicePage when ES100 is paired and connected',
        (tester) => runIosTest(() async {
              SharedPreferences.setMockInitialValues({
                es100PairedDeviceKey: 'es100-1',
                'es100.owner.es100-1': 'user-1',
                'uid': 'user-1',
              });
              await SharedPreferencesUtil.init();
              await loadPairedEs100();
              final device = _StubDeviceProvider(connected: false, remembered: true);
              addTearDown(device.dispose);

              var openedSettingsCount = 0;
              late BuildContext captured;
              await tester.pumpWidget(
                _host(
                  deviceProvider: device,
                  home: Scaffold(
                    body: Builder(
                      builder: (context) {
                        captured = context;
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                ),
              );
              await tester.pump();

              final handled = await openHomeDeepLink(
                captured,
                const HomeDeepLink('settings', id: 'device'),
                openSettings: () async => openedSettingsCount++,
              );
              await tester.pumpAndSettle();

              expect(handled, isTrue);
              expect(openedSettingsCount, 1);
              expect(find.byType(Es100DevicePage), findsOneWidget);
            }));
  });

  group('R2.1 & R3.3 ChatPage iOS unification and OmiFilterChip', () {
    testWidgets(
        'root standalone ChatPage shows Past Chats, New Chat, and Settings person_outline_rounded',
        (tester) => runIosTest(() async {
              final messages = _StubMessageProvider();
              addTearDown(messages.dispose);

              await tester.pumpWidget(
                _host(
                  messageProvider: messages,
                  home: const ChatPage(standalone: true),
                ),
              );
              await tester.pumpAndSettle();

              expect(find.byIcon(Icons.history_rounded), findsOneWidget);
              expect(find.byIcon(Icons.add_rounded), findsOneWidget);
              expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
              expect(find.bySemanticsLabel('Settings'), findsOneWidget);
              expect(find.byType(OmiBackButton), findsNothing);
            }));

    testWidgets(
        'pushed standalone ChatPage shows OmiBackButton and omits root Settings button',
        (tester) => runIosTest(() async {
              final messages = _StubMessageProvider();
              addTearDown(messages.dispose);

              await tester.pumpWidget(
                _host(
                  messageProvider: messages,
                  home: Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ChatPage(standalone: true, standaloneTitle: AppBrand.name),
                          ),
                        ),
                        child: const Text('push-chat'),
                      ),
                    ),
                  ),
                ),
              );

              await tester.tap(find.text('push-chat'));
              await tester.pumpAndSettle();

              expect(find.byType(OmiBackButton), findsOneWidget);
              expect(find.byIcon(Icons.history_rounded), findsOneWidget);
              expect(find.byIcon(Icons.add_rounded), findsOneWidget);
              expect(find.byIcon(Icons.person_outline_rounded), findsNothing);
            }));

    testWidgets(
        'modal ChatPage uses OmiFilterChip for request mode chips and zero ChoiceChip',
        (tester) => runIosTest(() async {
              final messages = _StubMessageProvider()
                ..messages = [
                  ServerMessage(
                    'm1',
                    DateTime.utc(2026),
                    'Hello',
                    MessageSender.human,
                    MessageType.text,
                    null,
                    false,
                    [],
                    [],
                    [],
                  ),
                ];
              addTearDown(messages.dispose);

              await tester.pumpWidget(
                _host(
                  messageProvider: messages,
                  home: Navigator(
                    onGenerateRoute: (_) => ChatSheetRoute<void>(
                      builder: (_) => const ChatPage(standalone: false),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(find.byType(OmiFilterChip), findsNWidgets(3));
              expect(find.byType(ChoiceChip), findsNothing);
              expect(find.text('Memory Q&A'), findsOneWidget);
              expect(find.text('Content ideas'), findsOneWidget);
              expect(find.text('Health data'), findsOneWidget);
            }));
  });

  group('R2.4 Es100HealthDetailPage sleep detail uses OmiFilterChip', () {
    testWidgets(
        'sleep detail renders OmiFilterChip overlays without ChoiceChip',
        (tester) => runIosTest(() async {
              final controller = Es100HealthController();
              addTearDown(controller.dispose);

              await tester.pumpWidget(
                _host(
                  home: Es100HealthDetailPage(controller: controller, page: HmHealthPage.sleep),
                ),
              );
              await tester.pumpAndSettle();

              expect(find.byType(OmiFilterChip), findsNWidgets(4));
              expect(find.byType(ChoiceChip), findsNothing);
            }));
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/geolocation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/chat/widgets/chat_chrome.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_tabs.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_graph_status.dart';
import 'package:omi/pages/conversation_detail/widgets/recording_scene.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_tab.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/message_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/platform/platform_manager.dart';

class _TestEnvFields implements EnvFields {
  @override
  String? get posthogApiKey => null;
  @override
  String? get apiBaseUrl => 'http://127.0.0.1:8080/';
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

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this.handler);

  final ({int status, String body}) Function(String method, Uri url) handler;

  @override
  int? maxConnectionsPerHost = 15;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return _FakeHttpRequest(handler(method, url));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpRequest implements HttpClientRequest {
  _FakeHttpRequest(this.result);
  final ({int status, String body}) result;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();
  @override
  bool followRedirects = false;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async => _FakeHttpResponse(result.status, result.body);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeHttpResponse(this.statusCode, String body) : _bytes = utf8.encode(body);
  final List<int> _bytes;

  @override
  final int statusCode;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _bytes.length;
  @override
  final HttpHeaders headers = _FakeHttpHeaders()..set('content-type', 'application/json');
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.value(_bytes).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  final _map = <String, List<String>>{};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add('$value');
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = ['$value'];
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  void forEach(void Function(String name, List<String> values) action) => _map.forEach(action);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

ServerConversation _conversation(
  String id, {
  ConversationVisibility visibility = ConversationVisibility.private_,
  Geolocation? geolocation,
}) {
  return ServerConversation(
    id: id,
    createdAt: DateTime.now(),
    structured: Structured('Morning sync', 'Overview'),
    visibility: visibility,
    geolocation: geolocation,
  );
}

Widget _host(Widget child, {ConversationDetailProvider? detailProvider, TargetPlatform platform = TargetPlatform.iOS}) {
  final app = MaterialApp(
    theme: ThemeData(useMaterial3: false, brightness: Brightness.light, platform: platform),
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
  if (detailProvider == null) return app;
  return ChangeNotifierProvider<ConversationDetailProvider>.value(value: detailProvider, child: app);
}

void main() {
  setUpAll(() {
    PlatformManager.initializeForLocalHarness();
    try {
      Env.init(_TestEnvFields());
    } catch (_) {
      // Env._instance is late final across tests in the same isolate.
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    Env.overrideApiBaseUrl('http://127.0.0.1:8080/');
  });

  tearDown(() {
    Env.clearApiBaseUrlOverride();
  });

  group('R1.1 ConversationDetailTabs on iOS', () {
    testWidgets('segmented tabs render Summary & highlights, Transcript, VisibilityLabel and switch cleanly',
        (tester) async {
      final detailProvider = ConversationDetailProvider();
      addTearDown(detailProvider.dispose);
      detailProvider.setCachedConversation(_conversation('c1', visibility: ConversationVisibility.shared));

      final controller = TabController(length: 2, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final tapped = <int>[];

      await tester.pumpWidget(
        _host(
          ConversationDetailTabs(
            controller: controller,
            onTap: tapped.add,
            segmented: true,
            showTranscript: true,
          ),
          detailProvider: detailProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('conversation_tab_summary')), findsOneWidget);
      expect(find.byKey(const Key('conversation_tab_transcript')), findsOneWidget);
      expect(find.byKey(const Key('conversation_visibility')), findsOneWidget);
      expect(find.text('Summary & highlights'), findsOneWidget);
      expect(find.text('Transcript'), findsOneWidget);
      expect(find.text('Shared'), findsOneWidget);

      // Programmatic switch to Transcript (simulating chart/highlight/search entry paths).
      controller.animateTo(1);
      await tester.pumpAndSettle();
      expect(controller.index, 1);

      // User taps back to Summary & highlights.
      await tester.tap(find.byKey(const Key('conversation_tab_summary')));
      await tester.pumpAndSettle();
      expect(controller.index, 0);
      expect(tapped, [0]);
    });

    testWidgets('segmented tabs scale at 200% Dynamic Type without overflow and keep visibility when showTranscript=false',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final detailProvider = ConversationDetailProvider();
      addTearDown(detailProvider.dispose);
      detailProvider.setCachedConversation(_conversation('c2', visibility: ConversationVisibility.shared));

      final controller = TabController(length: 2, vsync: const TestVSync());
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: _host(
            Column(
              children: [
                ConversationDetailTabs(controller: controller, onTap: (_) {}, segmented: true),
                ConversationDetailTabs(
                  controller: controller,
                  onTap: (_) {},
                  segmented: true,
                  showTranscript: false,
                ),
              ],
            ),
            detailProvider: detailProvider,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('conversation_visibility')), findsNWidgets(2));
      expect(tester.getSize(find.byKey(const Key('conversation_tab_summary'))).height, greaterThanOrEqualTo(44));
    });
  });

  group('R2.4 showConversationGraphStatus', () {
    testWidgets('uses showOmiSheet and OmiSpinner and Try Again instead of raw sheet/LinearProgressIndicator/Retry',
        (tester) async {
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showConversationGraphStatus(context, 'conv-graph-1'),
              child: const Text('open-graph'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-graph'));
      await tester.pumpAndSettle();

      expect(find.byType(OmiSheetScaffold), findsOneWidget);
      expect(find.text('Recording graph'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Try Again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });
  });

  group('R2.4 & R3.1 RecordingScene', () {
    testWidgets('renders coordinate topographic visual without static map asset, reloads on didUpdateWidget, and edits in OmiEditSheet',
        (tester) async {
      final requestedIds = <String>[];
      await HttpOverrides.runZoned(
        () async {
          final convWithCoords = _conversation(
            'scene-1',
            geolocation: Geolocation(latitude: 37.7749, longitude: -122.4194, locationType: 'cafe'),
          );
          final convWithoutCoords = _conversation('scene-2');

          await tester.pumpWidget(
            _host(
              SingleChildScrollView(
                child: RecordingScene(conversation: convWithCoords),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(requestedIds, contains('scene-1'));
          expect(find.text('37.7749° N, 122.4194° W'), findsOneWidget);
          expect(find.text('cafe'), findsOneWidget);
          expect(find.byType(Image), findsNothing);

          // Tapping Edit scene opens OmiEditSheet (not AlertDialog).
          await tester.tap(find.text('Edit scene'));
          await tester.pumpAndSettle();
          expect(find.byType(OmiEditSheet), findsOneWidget);
          expect(find.byType(AlertDialog), findsNothing);
          await tester.tap(find.byType(OmiCloseButton));
          await tester.pumpAndSettle();

          // didUpdateWidget reloads scene when conversation ID changes.
          await tester.pumpWidget(
            _host(
              SingleChildScrollView(
                child: RecordingScene(conversation: convWithoutCoords),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(requestedIds, contains('scene-2'));
          expect(find.text('37.7749° N, 122.4194° W'), findsNothing);
          expect(find.text('Recording location unavailable'), findsNothing);
          expect(find.byType(Image), findsNothing);
        },
        createHttpClient: (_) => _FakeHttpClient((method, url) {
          final match = RegExp(r'/conversations/([^/]+)/scene').firstMatch(url.path);
          if (match != null) requestedIds.add(match.group(1)!);
          return (status: 200, body: jsonEncode({'label': null, 'memories': const []}));
        }),
      );
    });

    testWidgets('long locationType scales at 200% Dynamic Type on 320pt width without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await HttpOverrides.runZoned(
        () async {
          final conv = _conversation(
            'scene-long',
            geolocation: Geolocation(
              latitude: 37.7749,
              longitude: -122.4194,
              locationType: 'Neighborhood Artisan Specialty Coffee Roastery & Workspace Lounge',
            ),
          );

          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: _host(SingleChildScrollView(child: RecordingScene(conversation: conv))),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          expect(tester.takeException(), isNull);
          expect(find.text('37.7749° N, 122.4194° W'), findsOneWidget);
        },
        createHttpClient: (_) => _FakeHttpClient((_, __) => (status: 200, body: '{"label":null,"memories":[]}')),
      );
    });
  });

  group('R2.1 ChatHeader at 200% Dynamic Type on iOS', () {
    testWidgets('renders chat_close and chat_drag_handle without overflow at 2.0x text scale', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final messages = MessageProvider();
        final apps = AppProvider();
        addTearDown(messages.dispose);
        addTearDown(apps.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<MessageProvider>.value(value: messages),
              ChangeNotifierProvider<AppProvider>.value(value: apps),
            ],
            child: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: MaterialApp(
                theme: ThemeData(useMaterial3: false, platform: TargetPlatform.iOS),
                locale: const Locale('en'),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  appBar: ChatHeader(provider: messages),
                  body: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('chat_close')), findsOneWidget);
        expect(find.byKey(const Key('chat_drag_handle')), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('R2.4 SummaryTab compliance', () {
    testWidgets('renders cleanly without Action items, Retry, CheckboxListTile, or LinearProgressIndicator',
        (tester) async {
      final detailProvider = ConversationDetailProvider();
      final connectivity = ConnectivityProvider();
      final actionItems = ActionItemsProvider();
      final conversations = ConversationProvider(isSignedIn: () => false);
      addTearDown(detailProvider.dispose);
      addTearDown(connectivity.dispose);
      addTearDown(actionItems.dispose);
      addTearDown(conversations.dispose);

      final conv = _conversation('summary-1')
        ..status = ConversationStatus.completed
        ..structured.actionItems.add(ActionItem('Send notes', completed: false));
      detailProvider.setCachedConversation(conv);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ConversationDetailProvider>.value(value: detailProvider),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity),
            ChangeNotifierProvider<ActionItemsProvider>.value(value: actionItems),
            ChangeNotifierProvider<ConversationProvider>.value(value: conversations),
          ],
          child: _host(const SummaryTab()),
        ),
      );
      await tester.pump();

      expect(find.byType(SummaryTab), findsOneWidget);
      expect(find.text('Action items'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    test('SummaryTab source enforces OmiCheckboxRow, Tasks copy, OmiSpinner, and couldNotLoadTasksTryAgain', () {
      final file = File('lib/pages/conversation_detail/widgets/summary_tab.dart');
      final source = file.readAsStringSync();

      expect(source, contains('OmiCheckboxRow('));
      expect(source, contains('context.l10n.tasks'));
      expect(source, contains('OmiSpinner('));
      expect(source, contains('context.l10n.couldNotLoadTasksTryAgain'));
      expect(source, contains('context.l10n.extractTasksAgain'));
      expect(source, isNot(contains('CheckboxListTile')));
      expect(source, isNot(contains('LinearProgressIndicator')));
      expect(source, isNot(contains("'Action items'")));
      expect(source, isNot(contains('l10n.retry')));
    });
  });
}

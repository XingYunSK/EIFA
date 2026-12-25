import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:http/http.dart' as http;
import 'package:omi/backend/http/action_items_api_contract.dart';
import 'package:omi/backend/http/http_pool_manager.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/action_items/action_items_page.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_highlights.dart';
import 'package:omi/pages/home/widgets/today_highlights_store.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/goals_provider.dart';
import 'package:omi/providers/task_integration_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/widgets/home_bottom_bar.dart';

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
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeHttpRequest(handler(method, url));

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
  Future<void> addStream(Stream<List<int>> stream) async => stream.drain<void>();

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
      Stream<List<int>>.value(_bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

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

class _LoadedIntegrations extends TaskIntegrationProvider {
  @override
  bool get hasLoaded => true;
  @override
  Future<void> loadFromBackend({bool silent = false, bool forceRefresh = false}) async {}
}

class _Observer extends NavigatorObserver {
  int pushes = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
  }
}

class _FakeHealthController extends Es100HealthController {
  final Map<Es100HealthMetric, List<Es100HealthSample>> _byMetric = {};

  void setSamples(Es100HealthMetric metric, List<Es100HealthSample> samples) {
    _byMetric[metric] = samples;
    notifyListeners();
  }

  @override
  List<Es100HealthSample> samplesDuring(ServerConversation conversation, Es100HealthMetric metric) {
    return _byMetric[metric] ?? const [];
  }
}

({int status, String body}) Function(String method, Uri url) _activeHttpHandler =
    (_, __) => (status: 404, body: '{}');

void main() {
  setUpAll(() {
    PlatformManager.initializeForLocalHarness();
    try {
      Env.init(_TestEnvFields());
    } catch (_) {}
    HttpOverrides.runZoned(
      () => HttpPoolManager.instance,
      createHttpClient: (_) => _FakeHttpClient((method, url) => _activeHttpHandler(method, url)),
    );
  });

  setUp(() async {
    _activeHttpHandler = (_, __) => (status: 404, body: '{}');
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    Env.overrideApiBaseUrl('http://127.0.0.1:8080/');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      es100Channel,
      (call) async => null,
    );
  });

  tearDown(() {
    Env.clearApiBaseUrlOverride();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      es100Channel,
      null,
    );
  });

  group('R2.3 & R3.1 TodayHighlights', () {
    testWidgets('uses local day bounds, 5-cover/photo selection, >=44pt expand target without triggering card open',
        (tester) async {
      final now = DateTime.now();
      final yesterdayLocalStart = DateTime(now.year, now.month, now.day - 1);
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 14, 30);

      // 1x1 transparent PNG base64 for photo cover branch.
      const tinyPngBase64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

      Map<String, dynamic> buildConversationJson({required String id, bool withPhoto = false}) => {
            'id': id,
            'created_at': yesterdayMidday.toUtc().toIso8601String(),
            'started_at': yesterdayMidday.toUtc().toIso8601String(),
            'finished_at': yesterdayMidday.add(const Duration(minutes: 5)).toUtc().toIso8601String(),
            'status': 'completed',
            'discarded': false,
            'structured': {
              'title': 'Design review',
              'overview': 'We agreed on local timezone bounds.',
              'category': 'work',
              'salience': 'highlight',
              'sections': [
                {
                  'heading': 'Key decision around local day bounds',
                  'body_markdown': 'Decided to use local midnight.',
                  'source_segment_ids': ['seg-1'],
                }
              ],
              'note_claims': [
                {
                  'text': 'Key decision around local day bounds',
                  'evidence_ids': ['seg-1'],
                  'provenance': 'transcript',
                  'target': 'overview',
                  'evidence_sources': [
                    {'id': 'ev-1', 'source_kind': 'speech', 'source_ref': 'seg-1'}
                  ],
                },
              ],
            },
            'transcript_segments': [
              {
                'id': 'seg-1',
                'text': 'Let us use local midnight instead of UTC+8.',
                'speaker': 'SPEAKER_00',
                'speaker_id': 0,
                'is_user': true,
                'start': 1.0,
                'end': 4.0,
              }
            ],
            'photos': withPhoto
                ? [
                    {
                      'id': 'photo-1',
                      'base64': tinyPngBase64,
                      'created_at': yesterdayMidday.toUtc().toIso8601String(),
                      'discarded': false,
                    }
                  ]
                : <Map<String, dynamic>>[],
          };

      final capturedStartDates = <String?>[];
      final observer = _Observer();

      _activeHttpHandler = (method, url) {
        if (url.path.endsWith('/v1/conversations')) {
          capturedStartDates.add(url.queryParameters['start_date']);
          return (
            status: 200,
            body: jsonEncode([buildConversationJson(id: 'conv-hl-1', withPhoto: true)]),
          );
        }
        if (url.path.endsWith('/v1/conversations/conv-hl-1')) {
          return (
            status: 200,
            body: jsonEncode(buildConversationJson(id: 'conv-hl-1', withPhoto: true)),
          );
        }
        return (status: 200, body: jsonEncode(const <String, dynamic>{}));
      };

      final health = Es100HealthController();
      addTearDown(health.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [observer],
          home: Scaffold(
            body: SingleChildScrollView(
              child: TodayHighlights(health: health),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pushesBefore = observer.pushes;

      // Trigger manual highlight refresh.
      await tester.tap(find.text('Generate now'));
      await tester.pumpAndSettle();

      expect(capturedStartDates, isNotEmpty);
      final parsedStart = DateTime.parse(capturedStartDates.first!).toLocal();
      expect(parsedStart, yesterdayLocalStart,
          reason: 'startDate must be local yesterday 00:00:00, not hardcoded UTC+8');

      expect(find.text('Design review'), findsOneWidget);
      // AI-distilled insight sits in the hero headline; raw ASR stays collapsed inside the drawer.
      expect(find.text('Key decision around local day bounds'), findsOneWidget);
      expect(find.textContaining('Let us use local midnight'), findsNothing);

      // Expand button must be >= 44x44pt and toggling it must NOT navigate.
      final expandFinder = find.text('View original excerpt');
      expect(expandFinder, findsOneWidget);
      final expandTarget = tester.getSize(
        find.ancestor(of: expandFinder, matching: find.byType(InkWell)).first,
      );
      expect(expandTarget.width, greaterThanOrEqualTo(kOmiMinTapTarget));
      expect(expandTarget.height, greaterThanOrEqualTo(kOmiMinTapTarget));

      await tester.tap(expandFinder);
      await tester.pumpAndSettle();

      expect(find.textContaining('Let us use local midnight instead of UTC+8.'), findsOneWidget);
      expect(find.text('Hide original excerpt'), findsOneWidget);
      expect(observer.pushes, pushesBefore, reason: 'tapping expand button must not push ConversationDetailPage');
      expect(find.byType(ConversationDetailPage), findsNothing);
    });

    testWidgets('uses /v1/conversations/highlights single-call path, caps Top-K, avoids detail fetch', (tester) async {
      final now = DateTime.now();
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 14, 0);
      final requestedPaths = <String>[];

      Map<String, dynamic> convMap(String id, String title, String quote) => {
            'id': id,
            'created_at': yesterdayMidday.toUtc().toIso8601String(),
            'started_at': yesterdayMidday.toUtc().toIso8601String(),
            'finished_at': yesterdayMidday.add(const Duration(minutes: 5)).toUtc().toIso8601String(),
            'status': 'completed',
            'discarded': false,
            'structured': {
              'title': title,
              'overview': 'Overview $id',
              'category': 'work',
              'salience': 'highlight',
              'highlight_quote': quote,
              'highlight_segment_ids': ['seg-$id'],
              'highlight_reason': 'Key takeaway $id',
              'sections': [],
            },
            'transcript_segments': [
              {
                'id': 'seg-$id',
                'text': quote,
                'speaker': 'SPEAKER_00',
                'speaker_id': 0,
                'is_user': true,
                'start': 1.0,
                'end': 5.0,
              }
            ],
            'photos': <Map<String, dynamic>>[],
          };

      final endpointItems = [
        for (var i = 1; i <= 6; i++)
          {
            'conversation_id': 'hl-$i',
            'conversation': convMap('hl-$i', 'Card $i', 'Memorable quote number $i from yesterday.'),
            'quote': 'Memorable quote number $i from yesterday.',
            'reason': 'Key takeaway hl-$i',
            'segment_id': 'seg-hl-$i',
            'segment_start': 1.0,
            'segment_end': 5.0,
            'score': 10.0 - i,
          }
      ];

      _activeHttpHandler = (method, url) {
        requestedPaths.add(url.path);
        if (url.path.endsWith('/v1/conversations/highlights')) {
          return (
            status: 200,
            body: jsonEncode({
              'highlights': endpointItems,
              'total_candidates': 6,
              'truncated': false,
            }),
          );
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Generate now'));
      await tester.pumpAndSettle();

      expect(requestedPaths, isNotEmpty);
      expect(requestedPaths.toSet(), equals({'/v1/conversations/highlights'}));
      expect(requestedPaths.length, lessThanOrEqualTo(2));
      expect(find.text('Card 1'), findsOneWidget);
      expect(find.textContaining('Memorable quote number 1'), findsOneWidget);
      // Capped to 5 despite 6 returned by server.
      expect(find.text('1 / 5'), findsOneWidget);

      // Share button meets >= 44x44pt tap target.
      final shareSize = tester.getSize(find.byKey(const Key('highlight_share_button')));
      expect(shareSize.width, greaterThanOrEqualTo(kOmiMinTapTarget));
      expect(shareSize.height, greaterThanOrEqualTo(kOmiMinTapTarget));
    });

    testWidgets('manual refresh bypasses partial ConversationProvider and falls back to /v1/conversations on 404',
        (tester) async {
      final now = DateTime.now();
      final yesterdayStart = DateTime(now.year, now.month, now.day - 1);
      final todayMidday = DateTime(now.year, now.month, now.day, 12, 0);
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 13, 0);
      final olderDay = DateTime(now.year, now.month, now.day - 2, 10, 0);
      final requestedPaths = <String>[];

      final provider = ConversationProvider(isSignedIn: () => false);
      addTearDown(provider.dispose);
      // Only today's conversation is loaded (even though hasMoreConversations defaults to false).
      provider.conversations = [
        ServerConversation.fromJson({
          'id': 'prov-today-only',
          'created_at': todayMidday.toUtc().toIso8601String(),
          'started_at': todayMidday.toUtc().toIso8601String(),
          'finished_at': todayMidday.add(const Duration(minutes: 4)).toUtc().toIso8601String(),
          'status': 'completed',
          'discarded': false,
          'structured': {'title': 'Today Talk', 'overview': 'Today', 'salience': 'highlight'},
          'transcript_segments': <Map<String, dynamic>>[],
          'photos': <Map<String, dynamic>>[],
        }),
      ];
      // Must NOT assume coverage just because hasMoreConversations == false.
      expect(tryCollectFromProvider(provider, yesterdayStart, DateTime(now.year, now.month, now.day)), isNull);

      final yesterdayConvJson = {
        'id': 'srv-yesterday',
        'created_at': yesterdayMidday.toUtc().toIso8601String(),
        'started_at': yesterdayMidday.toUtc().toIso8601String(),
        'finished_at': yesterdayMidday.add(const Duration(minutes: 4)).toUtc().toIso8601String(),
        'status': 'completed',
        'discarded': false,
        'structured': {
          'title': 'Server Fallback Talk',
          'overview': 'Loaded from /v1/conversations.',
          'category': 'work',
          'salience': 'highlight',
          'sections': [
            {
              'heading': 'Section reason',
              'body_markdown': '- note',
              'source_segment_ids': ['s1'],
            }
          ],
        },
        'transcript_segments': [
          {
            'id': 's1',
            'text': 'Fetched from backend even when provider only held today.',
            'speaker': 'SPEAKER_00',
            'speaker_id': 0,
            'is_user': true,
            'start': 1.0,
            'end': 4.0,
          }
        ],
        'photos': <Map<String, dynamic>>[],
      };

      // When provider actually covers <= yesterdayStart with eligible items, tryCollectFromProvider reuses it.
      provider.conversations = [
        ServerConversation.fromJson(yesterdayConvJson),
        ServerConversation.fromJson({
          'id': 'prov-older',
          'created_at': olderDay.toUtc().toIso8601String(),
          'started_at': olderDay.toUtc().toIso8601String(),
          'finished_at': olderDay.add(const Duration(minutes: 2)).toUtc().toIso8601String(),
          'status': 'completed',
          'discarded': false,
          'structured': {'title': 'Older', 'overview': 'Older'},
          'transcript_segments': <Map<String, dynamic>>[],
          'photos': <Map<String, dynamic>>[],
        }),
      ];
      final reused = tryCollectFromProvider(provider, yesterdayStart, DateTime(now.year, now.month, now.day));
      expect(reused, isNotNull);
      expect(reused!.map((c) => c.id), equals(['srv-yesterday']));

      _activeHttpHandler = (method, url) {
        requestedPaths.add(url.path);
        if (url.path.endsWith('/v1/conversations/highlights')) {
          return (status: 404, body: '{}');
        }
        if (url.path.endsWith('/v1/conversations')) {
          return (status: 200, body: jsonEncode([yesterdayConvJson]));
        }
        if (url.path.endsWith('/v1/conversations/srv-yesterday')) {
          return (status: 200, body: jsonEncode(yesterdayConvJson));
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<ConversationProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: buildOmiTheme(brightness: Brightness.dark),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Generate now'));
      await tester.pumpAndSettle();

      expect(requestedPaths, contains('/v1/conversations/highlights'));
      expect(requestedPaths, contains('/v1/conversations'));
      expect(find.text('Server Fallback Talk'), findsOneWidget);
      expect(find.text('Loaded from /v1/conversations.'), findsOneWidget);
      expect(find.textContaining('Fetched from backend even when provider only held today'), findsNothing);

      await tester.tap(find.text('View original excerpt'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fetched from backend even when provider only held today'), findsOneWidget);
    });

    testWidgets('reacts to Es100HealthController updates with symmetric biometric window, swipe, hide+undo, and cache',
        (tester) async {
      final now = DateTime.now();
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 15, 0);
      final originSec = yesterdayMidday.millisecondsSinceEpoch ~/ 1000;

      Map<String, dynamic> convMap(String id, String title, String quote) => {
            'id': id,
            'created_at': yesterdayMidday.toUtc().toIso8601String(),
            'started_at': yesterdayMidday.toUtc().toIso8601String(),
            'finished_at': yesterdayMidday.add(const Duration(minutes: 5)).toUtc().toIso8601String(),
            'status': 'completed',
            'discarded': false,
            'structured': {
              'title': title,
              'overview': 'Overview $id',
              'category': 'work',
              'salience': 'highlight',
              'sections': [
                {
                  'heading': 'Reason $id',
                  'body_markdown': '- detail',
                  'source_segment_ids': ['seg-$id'],
                }
              ],
            },
            'transcript_segments': [
              {
                'id': 'seg-$id',
                'text': quote,
                'speaker': 'SPEAKER_00',
                'speaker_id': 0,
                'is_user': true,
                'start': 10.0,
                'end': 14.0,
              }
            ],
            'photos': <Map<String, dynamic>>[],
          };

      final payload = jsonEncode({
        'highlights': [
          {
            'conversation_id': 'c1',
            'conversation': convMap('c1', 'First Highlight', 'We finalized the Q4 roadmap today.'),
            'quote': 'We finalized the Q4 roadmap today.',
            'reason': 'Reason c1',
            'segment_id': 'seg-c1',
            'segment_start': 10.0,
            'segment_end': 14.0,
            'score': 8.0,
          },
          {
            'conversation_id': 'c2',
            'conversation': convMap('c2', 'Second Highlight', 'Dinner with Alex was unforgettable.'),
            'quote': 'Dinner with Alex was unforgettable.',
            'reason': 'Reason c2',
            'segment_id': 'seg-c2',
            'segment_start': 10.0,
            'segment_end': 14.0,
            'score': 6.0,
          },
        ],
        'total_candidates': 2,
        'truncated': false,
      });

      var networkCalls = 0;
      _activeHttpHandler = (method, url) {
        networkCalls++;
        if (url.path.endsWith('/v1/conversations/highlights')) {
          return (status: 200, body: payload);
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      Widget buildHost() => MaterialApp(
            theme: buildOmiTheme(brightness: Brightness.dark),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
          );

      await tester.pumpWidget(buildHost());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Generate now'));
      await tester.pumpAndSettle();
      expect(find.text('First Highlight'), findsOneWidget);
      expect(find.textContaining('BPM'), findsNothing);

      // Late Es100HealthController sync arrives 12s AFTER segment end (within +30s symmetric window).
      health.setSamples(Es100HealthMetric.heart, [(timestamp: originSec + 26, value: 118, secondary: null)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('118 BPM'), findsOneWidget);

      // Swipe left (negative velocity) switches to Second Highlight.
      await tester.fling(find.byKey(const Key('today_highlights_swipe_area')), const Offset(-300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('Second Highlight'), findsOneWidget);

      // Dismiss Second Highlight -> falls back to First Highlight and shows Undo toast.
      await tester.tap(find.byKey(const Key('highlight_dismiss_button')));
      await tester.pumpAndSettle();
      expect(find.text('First Highlight'), findsOneWidget);
      expect(find.text('Highlight hidden.'), findsOneWidget);

      // Tap Undo -> restores Second Highlight.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Second Highlight'), findsOneWidget);

      // Dismiss again without Undo -> persists across full widget rebuild, and local cache avoids empty noon state.
      await tester.tap(find.byKey(const Key('highlight_dismiss_button')));
      await tester.pumpAndSettle();
      final callsBeforeRebuild = networkCalls;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildHost());
      await tester.pumpAndSettle();

      expect(find.text('First Highlight'), findsOneWidget);
      expect(find.text('Second Highlight'), findsNothing);
      // Cached hydration works even without needing another manual tap before noon.
      expect(networkCalls, callsBeforeRebuild);
    });

    testWidgets('falls back to most recent active day when yesterday has no notes (endpoint & 404 fallback)',
        (tester) async {
      final now = DateTime.now();
      final fourDaysAgo = DateTime(now.year, now.month, now.day - 4, 15, 0);
      final sixDaysAgo = DateTime(now.year, now.month, now.day - 6, 11, 0);
      final resolvedDateStr = TodayHighlightsStore.dayKey(fourDaysAgo);

      Map<String, dynamic> convMap(String id, DateTime when, String title, String quote) => {
            'id': id,
            'created_at': when.toUtc().toIso8601String(),
            'started_at': when.toUtc().toIso8601String(),
            'finished_at': when.add(const Duration(minutes: 5)).toUtc().toIso8601String(),
            'status': 'completed',
            'discarded': false,
            'structured': {
              'title': title,
              'overview': 'Overview $id',
              'category': 'work',
              'salience': 'highlight',
              'sections': [
                {
                  'heading': 'Reason $id',
                  'body_markdown': '- detail',
                  'source_segment_ids': ['seg-$id'],
                }
              ],
            },
            'transcript_segments': [
              {
                'id': 'seg-$id',
                'text': quote,
                'speaker': 'SPEAKER_00',
                'speaker_id': 0,
                'is_user': true,
                'start': 1.0,
                'end': 4.0,
              }
            ],
            'photos': <Map<String, dynamic>>[],
          };

      var use404Fallback = false;
      _activeHttpHandler = (method, url) {
        if (url.path.endsWith('/v1/conversations/highlights')) {
          if (use404Fallback) return (status: 404, body: '{}');
          return (
            status: 200,
            body: jsonEncode({
              'highlights': [
                {
                  'conversation_id': 'recent-4d',
                  'conversation': convMap('recent-4d', fourDaysAgo, 'Dec 8 Product Review', 'Shipped the new highlight flow.'),
                  'quote': 'Shipped the new highlight flow.',
                  'reason': 'Reason recent-4d',
                  'segment_id': 'seg-recent-4d',
                  'segment_start': 1.0,
                  'segment_end': 4.0,
                  'score': 7.5,
                }
              ],
              'total_candidates': 1,
              'truncated': false,
              'resolved_date': resolvedDateStr,
              'is_fallback': true,
            }),
          );
        }
        if (url.path.endsWith('/v1/conversations')) {
          final hasEndDate = url.queryParameters.containsKey('end_date');
          if (!hasEndDate) {
            // Yesterday query returns nothing.
            return (status: 200, body: jsonEncode(const <Map<String, dynamic>>[]));
          }
          // 14-day lookback returns both 4-days-ago and 6-days-ago; only 4-days-ago must be shown.
          return (
            status: 200,
            body: jsonEncode([
              convMap('recent-4d', fourDaysAgo, 'Fallback Recent Talk', 'Picked latest active day cleanly.'),
              convMap('older-6d', sixDaysAgo, 'Older Six Days Talk', 'Should not mix older day.'),
            ]),
          );
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      // 1) Endpoint fallback in Chinese locale: renders "近期高光 · <date>"
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('手动生成'));
      await tester.pumpAndSettle();

      expect(find.textContaining('近期高光 ·'), findsOneWidget);
      expect(find.text('Dec 8 Product Review'), findsOneWidget);

      // 2) Legacy 404 fallback in English locale: renders "Recent highlights · <date>" from latest active day only.
      use404Fallback = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Generate now'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Recent highlights ·'), findsOneWidget);
      expect(find.text('Fallback Recent Talk'), findsOneWidget);
      expect(find.text('Older Six Days Talk'), findsNothing);
    });

    testWidgets('normalizes full-width ASCII and shows AI insight above collapsible raw ASR drawer in zh',
        (tester) async {
      final now = DateTime.now();
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 16, 0);

      _activeHttpHandler = (method, url) {
        if (url.path.endsWith('/v1/conversations/highlights')) {
          return (
            status: 200,
            body: jsonEncode({
              'highlights': [
                {
                  'conversation_id': 'c-zh-ai',
                  'conversation': {
                    'id': 'c-zh-ai',
                    'created_at': yesterdayMidday.toUtc().toIso8601String(),
                    'started_at': yesterdayMidday.toUtc().toIso8601String(),
                    'finished_at': yesterdayMidday.add(const Duration(minutes: 4)).toUtc().toIso8601String(),
                    'status': 'completed',
                    'discarded': false,
                    'structured': {
                      'title': '认证沟通',
                      'overview': '认证工作仍在进行；对话提及质量管理等认证已具备，FCC 等认证仍在办理。',
                      'category': 'work',
                      'salience': 'highlight',
                      'sections': [
                        {
                          'heading': '认证进展',
                          'body_markdown': '- FCC 认证办理中',
                          'source_segment_ids': ['s1'],
                        }
                      ],
                    },
                    'transcript_segments': [
                      {
                        'id': 's1',
                        'text': 'ＦＣＣ啊这种，我们目前还在做。ＯＫ',
                        'speaker': 'SPEAKER_00',
                        'speaker_id': 0,
                        'is_user': true,
                        'start': 2.0,
                        'end': 6.0,
                      }
                    ],
                    'photos': <Map<String, dynamic>>[],
                  },
                  'quote': '认证工作仍在进行；对话提及质量管理等认证已具备，FCC 等认证仍在办理。',
                  'reason': 'ＦＣＣ啊这种，我们目前还在做。ＯＫ',
                  'segment_id': 's1',
                  'segment_start': 2.0,
                  'segment_end': 6.0,
                  'score': 9.0,
                }
              ],
              'total_candidates': 1,
              'truncated': false,
            }),
          );
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('手动生成'));
      await tester.pumpAndSettle();

      expect(find.text('认证工作仍在进行；对话提及质量管理等认证已具备，FCC 等认证仍在办理。'), findsOneWidget);
      expect(find.textContaining('FCC啊这种'), findsNothing);
      expect(find.text('查看原声片段'), findsOneWidget);

      await tester.tap(find.text('查看原声片段'));
      await tester.pumpAndSettle();
      expect(find.textContaining('FCC啊这种，我们目前还在做。OK'), findsOneWidget);
      expect(find.text('收起原声片段'), findsOneWidget);
    });

    testWidgets('shows social format pill, creator angle inline, force_refresh on manual refresh, and excerpt drawer',
        (tester) async {
      final now = DateTime.now();
      final yesterdayMidday = DateTime(now.year, now.month, now.day - 1, 15, 0);
      final requestedQueries = <Map<String, String>>[];

      _activeHttpHandler = (method, url) {
        if (url.path.endsWith('/v1/conversations/highlights')) {
          requestedQueries.add(url.queryParameters);
          return (
            status: 200,
            body: jsonEncode({
              'highlights': [
                {
                  'conversation_id': 'c-social-card',
                  'conversation': {
                    'id': 'c-social-card',
                    'created_at': yesterdayMidday.toUtc().toIso8601String(),
                    'started_at': yesterdayMidday.toUtc().toIso8601String(),
                    'finished_at': yesterdayMidday.add(const Duration(minutes: 6)).toUtc().toIso8601String(),
                    'status': 'completed',
                    'discarded': false,
                    'structured': {
                      'title': '短视频转化复盘',
                      'overview': '复盘了测试视频转化。',
                      'category': 'work',
                      'salience': 'highlight',
                      'highlight_quote': '前三秒不讲参数：留存从28%拉到54%，私信从6条到31条',
                      'highlight_reason': '开头直接甩出数据反差，拆解痛点画面如何胜过参数，适合投放人评论。',
                      'highlight_segment_ids': ['v1'],
                    },
                    'transcript_segments': [
                      {
                        'id': 'v1',
                        'text': 'A版一上来念参数留存只有28%，B版放痛点画面留存54%，私信31条。',
                        'speaker': 'SPEAKER_00',
                        'speaker_id': 0,
                        'is_user': true,
                        'start': 5.0,
                        'end': 16.0,
                      }
                    ],
                    'photos': <Map<String, dynamic>>[],
                  },
                  'quote': '前三秒不讲参数：留存从28%拉到54%，私信从6条到31条',
                  'reason': '开头直接甩出数据反差，拆解痛点画面如何胜过参数，适合投放人评论。',
                  'social_angle': 'case_study',
                  'suggested_format': 'spoken',
                  'segment_id': 'v1',
                  'segment_start': 5.0,
                  'segment_end': 16.0,
                  'score': 9.2,
                }
              ],
              'total_candidates': 1,
              'truncated': false,
            }),
          );
        }
        return (status: 404, body: '{}');
      };

      final health = _FakeHealthController();
      addTearDown(health.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.dark),
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: TodayHighlights(health: health))),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('手动生成'));
      await tester.pumpAndSettle();

      expect(requestedQueries, isNotEmpty);
      expect(requestedQueries.last['force_refresh'], 'true');
      // Social hook, suggested format pill, and creator angle are all visible immediately.
      expect(find.text('前三秒不讲参数：留存从28%拉到54%，私信从6条到31条'), findsOneWidget);
      expect(find.text('适合 · 60s 口播'), findsOneWidget);
      expect(find.text('开头直接甩出数据反差，拆解痛点画面如何胜过参数，适合投放人评论。'), findsOneWidget);
      // Distinct raw transcript stays collapsed behind "查看原声片段".
      expect(find.textContaining('A版一上来念参数留存只有28%'), findsNothing);
      expect(find.text('查看原声片段'), findsOneWidget);

      await tester.tap(find.text('查看原声片段'));
      await tester.pumpAndSettle();
      expect(find.textContaining('A版一上来念参数留存只有28%'), findsOneWidget);
      expect(find.text('收起原声片段'), findsOneWidget);
    });
  });

  group('R2.3 & R1.3 ActionItemsPage overflow menu and FAB clearance', () {
    testWidgets('overflow menu omits duplicate Export / Show Completed items and FAB uses homeBottomClearance',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final provider = composeTypedActionItemsProvider(
        ActionItemsApi(
          baseUrl: 'http://fixture.invalid/',
          send: (_) async => http.Response(
            jsonEncode({
              'action_items': [
                {
                  'id': 'task-1',
                  'description': 'Review local day bounds',
                  'completed': false,
                }
              ],
              'has_more': false,
            }),
            200,
          ),
        ),
      );
      addTearDown(provider.dispose);
      await provider.ensureLoaded();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ActionItemsProvider>.value(value: provider),
            ChangeNotifierProvider(create: (_) => GoalsProvider()),
            ChangeNotifierProvider<TaskIntegrationProvider>(create: (_) => _LoadedIntegrations()),
          ],
          child: MediaQuery(
            data: const MediaQueryData(viewPadding: EdgeInsets.only(bottom: 34)),
            child: MaterialApp(
              locale: const Locale('en'),
              theme: buildOmiTheme(brightness: Brightness.dark),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const HomeBottomInsetScope(
                bottomBarVisible: true,
                child: Scaffold(body: ActionItemsPage()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify FAB bottom clearance respects HomeBottomInsetScope(bottomBarVisible: true).
      final fabPositioned = tester.widget<Positioned>(
        find.ancestor(of: find.byType(FloatingActionButton), matching: find.byType(Positioned)),
      );
      expect(fabPositioned.bottom, kHomeScrollEndPadding);

      // Open overflow menu and verify no duplicated Export / Show Completed controls.
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();

      final l10n = AppLocalizations.of(tester.element(find.byType(ActionItemsPage)));
      expect(find.text(l10n.selectActionItems), findsOneWidget);
      expect(find.text(l10n.selectAllTasksMenu), findsOneWidget);
      expect(find.text(l10n.taskIntegrations), findsNothing);
      expect(find.text(l10n.showCompletedTasks), findsNothing);
      expect(find.text(l10n.hideCompletedTasks), findsNothing);
    });
  });

  group('R2.3 OmiIconButton calendar filter target size', () {
    testWidgets('calendar OmiIconButton meets >= 44x44pt tap target', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOmiTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Center(
              child: OmiIconButton(
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: 'Filter by date',
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byType(OmiIconButton));
      expect(size.width, greaterThanOrEqualTo(kOmiMinTapTarget));
      expect(size.height, greaterThanOrEqualTo(kOmiMinTapTarget));
    });
  });
}

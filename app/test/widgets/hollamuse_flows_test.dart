import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:omi/services/hollamuse_session.dart';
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

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this.handler);
  final ({int status, String body}) Function(String method, Uri url, String body) handler;

  @override
  int? maxConnectionsPerHost = 15;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeHttpRequest(method, url, handler);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpRequest implements HttpClientRequest {
  _FakeHttpRequest(this.method, this.url, this.handler);
  @override
  final String method;
  final Uri url;
  final ({int status, String body}) Function(String method, Uri url, String body) handler;
  final _chunks = <int>[];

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
    await for (final chunk in stream) {
      _chunks.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final result = handler(method, url, utf8.decode(_chunks));
    return _FakeHttpResponse(result.status, result.body);
  }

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

typedef _CookieHandler = ({int status, String body, List<String> setCookies}) Function(
  String method,
  Uri url,
  Map<String, String> headers,
  String body,
);

class _CookieHttpClient implements HttpClient {
  _CookieHttpClient(this.handler);
  final _CookieHandler handler;
  @override
  int? maxConnectionsPerHost = 15;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _CookieHttpRequest(method, url, handler);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CookieHttpRequest implements HttpClientRequest {
  _CookieHttpRequest(this.method, this.url, this.handler);
  @override
  final String method;
  final Uri url;
  final _CookieHandler handler;
  final _chunks = <int>[];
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
    await for (final chunk in stream) {
      _chunks.addAll(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final reqHeaders = <String, String>{};
    headers.forEach((name, values) => reqHeaders[name] = values.join(','));
    final res = handler(method, url, reqHeaders, utf8.decode(_chunks));
    final respHeaders = _FakeHttpHeaders()..set('content-type', 'application/json');
    for (final c in res.setCookies) {
      respHeaders.add('set-cookie', c);
    }
    return _CookieHttpResponse(res.status, res.body, respHeaders);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CookieHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  _CookieHttpResponse(this.statusCode, String body, this.headers) : _bytes = utf8.encode(body);
  final List<int> _bytes;
  @override
  final int statusCode;
  @override
  final HttpHeaders headers;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _bytes.length;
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
        '${es100OwnerKeyPrefix}es100-band-1': 'user-1',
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

  group('R2.5 HollaMuseLogin localization, OmiCheckboxRow, liveRegion, and phone trim', () {
    testWidgets('renders English localized copy without Chinese, uses OmiCheckboxRow, and marks errors liveRegion',
        (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var smsRequests = 0;
      String? sentPhone;

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: HollaMuseLogin(onSignIn: () {}),
              ),
              locale: const Locale('en'),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Sign in to Hollamuse'), findsOneWidget);
          expect(find.text('Verification code'), findsOneWidget);
          expect(find.text('Get code'), findsOneWidget);
          expect(find.text('Invite code (optional)'), findsOneWidget);
          expect(find.text('I have read and agree to the Terms of Service and Privacy Policy'), findsOneWidget);
          expect(find.text('Sign In'), findsOneWidget);

          // Must use OmiCheckboxRow instead of CheckboxListTile.
          expect(find.byType(OmiCheckboxRow), findsOneWidget);
          expect(find.byType(CheckboxListTile), findsNothing);

          // Assert no CJK text leaks into the English UI.
          final cjk = RegExp(r'[\u4e00-\u9fff]');
          for (final text in tester.widgetList<Text>(find.byType(Text))) {
            expect(cjk.hasMatch(text.data ?? ''), isFalse, reason: 'Unexpected Chinese text in en locale: ${text.data}');
          }

          // Enter 11-digit phone and tap Get code -> error renders inside Semantics(liveRegion: true).
          await tester.enterText(find.byType(TextField).first, '13800138000');
          await tester.pump();
          await tester.tap(find.text('Get code'));
          await tester.pumpAndSettle();

          expect(smsRequests, 1);
          expect(sentPhone, '13800138000');
          final errorFinder = find.text('Invalid phone number');
          expect(errorFinder, findsOneWidget);
          final semantics = tester.widget<Semantics>(
            find.ancestor(of: errorFinder, matching: find.byType(Semantics)).first,
          );
          expect(semantics.properties.liveRegion, isTrue);
        },
        createHttpClient: (_) => _FakeHttpClient((method, url, body) {
          if (url.path == '/api/auth/policy') {
            return (status: 200, body: jsonEncode({'terms_version': '2026-01'}));
          }
          if (url.path == '/api/auth/mobile/sms/send') {
            smsRequests++;
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            sentPhone = decoded['phone'] as String?;
            return (status: 400, body: jsonEncode({'detail': {'message': 'Invalid phone number'}}));
          }
          return (status: 404, body: '{}');
        }),
      );
    });

    testWidgets('supports switching to Password login and handles phone_required flow', (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? loginOrigin;
      Map<String, dynamic>? loginBody;

      await HttpOverrides.runZoned(
        () async {
          final session = HollaMuseSession();
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: HollaMuseLogin(onSignIn: () {}, session: session),
              ),
              locale: const Locale('en'),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Password'));
          await tester.pumpAndSettle();

          expect(find.text('Account / Phone / Email'), findsOneWidget);
          expect(find.text('Password'), findsNWidgets(2)); // tab + field label

          await tester.enterText(find.byType(TextField).at(0), 'alice@hollamuse.com');
          await tester.enterText(find.byType(TextField).at(1), 'secret123');
          await tester.tap(find.byType(OmiCheckboxRow));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Sign In'));
          await tester.pumpAndSettle();

          expect(loginBody?['identifier'], 'alice@hollamuse.com');
          expect(loginBody?['password'], 'secret123');
          expect(loginOrigin, 'https://www.hollamuse.com');
          expect(find.text('Bind Phone Number'), findsOneWidget);
          expect(find.text('Bind & Sign In'), findsOneWidget);
        },
        createHttpClient: (_) => _CookieHttpClient((method, url, headers, body) {
          if (url.path == '/api/auth/policy') {
            return (status: 200, body: jsonEncode({'terms_version': '2026-10-11'}), setCookies: const <String>[]);
          }
          if (url.path == '/api/users/login') {
            loginOrigin = headers['origin'];
            loginBody = jsonDecode(body) as Map<String, dynamic>;
            return (
              status: 200,
              body: jsonEncode({
                'status': 'phone_required',
                'flow_id': 'flow-pwd-1',
                'terms_version': '2026-10-11',
              }),
              setCookies: const ['auth_browser=browser-tok-1; Path=/; HttpOnly; Expires=Sun, 13 Dec 2026 12:00:00 GMT'],
            );
          }
          return (status: 404, body: '{}', setCookies: const <String>[]);
        }),
      );
    });

    test('HollaMuseSession passwordLogin, cookie refresh, and cookie logout send Origin and Cookie headers', () async {
      final recorded = <({String method, String path, String? origin, String? cookie})>[];

      await HttpOverrides.runZoned(
        () async {
          final session = HollaMuseSession();
          final step = await session.passwordLogin('13800138000', 'pass123');
          expect(step.completed, isTrue);

          final saved = await session.saved();
          expect(saved?['account_id'], 'usr-1');
          expect(saved?['auth_mode'], 'cookie');
          expect(saved?['masked_phone'], '138****8000');

          final refreshed = await session.token('hm_usr-1', rejected: 'acc-1');
          expect(refreshed, 'acc-2');

          await session.logout();
          expect(await session.saved(), isNull);
        },
        createHttpClient: (_) => _CookieHttpClient((method, url, headers, body) {
          recorded.add((method: method, path: url.path, origin: headers['origin'], cookie: headers['cookie']));
          if (url.path == '/api/users/login') {
            return (
              status: 200,
              body: jsonEncode({
                'status': 'authenticated',
                'token': 'acc-1',
                'expires_in': 3600,
                'user': {'id': 'usr-1', 'phone': '13800138000'},
              }),
              setCookies: const [
                'csrf_hint=ok; Expires=Sun, 13 Dec 2026 12:00:00 GMT; Path=/',
                'auth_refresh=ref-1; Expires=Tue, 12 Jan 2027 12:00:00 GMT; HttpOnly; Path=/api/auth; SameSite=lax',
              ],
            );
          }
          if (url.path == '/api/auth/refresh') {
            return (
              status: 200,
              body: jsonEncode({
                'status': 'authenticated',
                'token': 'acc-2',
                'expires_in': 3600,
                'user': {'id': 'usr-1', 'phone': '13800138000'},
              }),
              setCookies: const ['auth_refresh=ref-2; HttpOnly; Path=/api/auth'],
            );
          }
          if (url.path == '/api/auth/logout') {
            return (status: 204, body: '', setCookies: const <String>[]);
          }
          return (status: 404, body: '{}', setCookies: const <String>[]);
        }),
      );

      expect(recorded.map((e) => e.path), ['/api/users/login', '/api/auth/refresh', '/api/auth/logout']);
      for (final req in recorded) {
        expect(req.origin, 'https://www.hollamuse.com');
      }
      expect(recorded[1].cookie, 'auth_refresh=ref-1');
      expect(recorded[2].cookie, 'auth_refresh=ref-2');
    });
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
        '${es100OwnerKeyPrefix}es100-1': 'user-1',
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

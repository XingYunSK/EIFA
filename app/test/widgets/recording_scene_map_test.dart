import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/geolocation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversation_detail/widgets/recording_scene.dart';
import 'package:omi/services/ios_map_snapshot.dart';
import 'package:omi/utils/platform/platform_manager.dart';

class _TestEnvFields implements EnvFields {
  @override
  String get apiBaseUrl => 'http://127.0.0.1:8080/';
  @override
  bool? get useAuthCustomToken => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => '';
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._handler);
  final ({int status, String body}) Function(String method, Uri url) _handler;

  @override
  int? maxConnectionsPerHost = 15;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _FakeHttpClientRequest(_handler(method, url));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._response);
  final ({int status, String body}) _response;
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
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse(_response.status, _response.body);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeHttpClientResponse(this.statusCode, String body) : _bytes = utf8.encode(body);
  @override
  final int statusCode;
  @override
  String get reasonPhrase => 'OK';
  final List<int> _bytes;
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
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map.putIfAbsent(name.toLowerCase(), () => []).add('$value');
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) => _map[name.toLowerCase()] = ['$value'];
  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;
  @override
  void forEach(void Function(String name, List<String> values) action) => _map.forEach(action);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

// Valid 1x1 transparent PNG.
final Uint8List _kOnePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData(useMaterial3: false, brightness: Brightness.light, platform: TargetPlatform.iOS),
    locale: const Locale('zh'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  const channel = MethodChannel('com.omi.ios/map_snapshot');

  setUpAll(() {
    PlatformManager.initializeForLocalHarness();
    try {
      Env.init(_TestEnvFields());
    } catch (_) {}
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    Env.overrideApiBaseUrl('http://127.0.0.1:8080/');
    IosMapSnapshotService.clearCacheForTesting();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    Env.clearApiBaseUrlOverride();
  });

  testWidgets('renders native MapKit snapshot, reverse-geocoded address, and opens map on tap', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'renderSnapshot') return _kOnePixelPng;
        if (call.method == 'reverseGeocode') return '上海市徐汇区 · 宜山路';
        return null;
      });

      (double, double)? openedCoords;
      final conv = ServerConversation(
        id: 'map-1',
        createdAt: DateTime(2026, 12, 22, 18, 18),
        structured: Structured('录音', '概览'),
        geolocation: Geolocation(latitude: 31.17239, longitude: 121.40255),
      );

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(
            _host(
              RecordingScene(
                conversation: conv,
                onOpenMap: (lat, lon) => openedCoords = (lat, lon),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(Image), findsOneWidget);
          expect(find.text('上海市徐汇区 · 宜山路'), findsOneWidget);
          expect(find.text('已定位，暂无地址'), findsNothing);
          expect(find.text('打开地图'), findsOneWidget);

          await tester.tap(find.byType(Image));
          await tester.pump();
          expect(openedCoords, (31.17239, 121.40255));
        },
        createHttpClient: (_) => _FakeHttpClient((_, __) => (status: 200, body: '{"label":null,"memories":[]}')),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('falls back to topographic canvas when native snapshot returns null', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async {
        return null;
      });

      final conv = ServerConversation(
        id: 'map-fallback',
        createdAt: DateTime(2026, 12, 22, 18, 18),
        structured: Structured('录音', '概览'),
        geolocation: Geolocation(latitude: 31.17239, longitude: 121.40254),
      );

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(_host(RecordingScene(conversation: conv)));
          await tester.pumpAndSettle();

          expect(find.byType(Image), findsNothing);
          expect(find.text('已定位，暂无地址'), findsOneWidget);
          expect(find.text('31.1724° N, 121.4025° E'), findsOneWidget);
        },
        createHttpClient: (_) => _FakeHttpClient((_, __) => (status: 200, body: '{"label":null,"memories":[]}')),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

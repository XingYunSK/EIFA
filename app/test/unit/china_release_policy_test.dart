import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/http/shared.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/backend_url_override.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';
import 'package:omi/services/connectivity_service.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/health.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('China release uses the pinned backend for HTTP and websocket credentials', () {
    const backend =
        String.fromEnvironment('HOLLAMUSE_API_BASE_URL', defaultValue: String.fromEnvironment('OMI_API_BASE_URL'));
    const fixture = 'https://api.hollamuse.example/';
    if (!AppBrand.chinaRelease || backend != fixture) return;
    expect(Env.configuredApiBaseUrl, fixture);
    final probes = connectivityProbeOptions(
      physicalQualification: false,
      profile: AppEnvironmentProfile.production,
      apiBaseUrl: Env.configuredApiBaseUrl,
    );
    expect(probes.single.uri, Uri.parse('${fixture}v1/health'));
    Env.validateStartupRouting(productionFamily: true, configuredApiBaseUrl: backend);
    expect(BackendUrlOverride.restore('https://other.example/'), isFalse);
    expect(shouldAttachOmiCredentials(fixture), isTrue);
    expect(shouldAttachOmiCredentials('wss://api.hollamuse.example/v4/listen'), isTrue);
    for (final url in [
      'https://api.omi.me/',
      'http://api.hollamuse.example/',
      'https://api.hollamuse.example:8443/',
      'https://api.hollamuse.example.other.test/'
    ]) {
      expect(shouldAttachOmiCredentials(url), isFalse);
    }
  });

  test('China AI consent requires the current disclosure for each account', () async {
    if (!AppBrand.chinaRelease || AppBrand.aiConsentVersion != 'test-v2') return;
    SharedPreferences.setMockInitialValues({
      'uid': 'alice',
      'aiConsentGiven': true,
      'hollamuseAiConsent:alice:test-v1': true,
    });
    await SharedPreferencesUtil.init();
    final prefs = SharedPreferencesUtil();
    expect(prefs.allowsAiProcessing, isFalse);
    expect(await prefs.recordAiConsent('bob'), isFalse);
    expect(await prefs.recordAiConsent('alice'), isTrue);
    expect(prefs.allowsAiProcessing, isTrue);
    await prefs.saveString('uid', 'bob');
    expect(prefs.allowsAiProcessing, isFalse);
  });

  test('ES100 release allowlist filters data and skips unrelated hardware commands', () async {
    if (!AppBrand.chinaRelease) return;
    const configured = String.fromEnvironment('HOLLAMUSE_ES100_HEALTH_METRICS');
    if (configured != '' && configured != 'heart') return;
    final methods = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(es100Channel, (call) async {
      methods.add(call.method);
      return switch (call.method) {
        'healthActivity' => {'heart': 73, 'calories': 5000, 'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000},
        'healthFrameCount' => 0,
        _ => throw StateError('Unexpected method: ${call.method}'),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(es100Channel, null));
    var prepared = false;
    final snapshot = await readEs100Health('band',
        isCurrent: () => true,
        beforeRead: () async {
          prepared = true;
        });
    expect(snapshot.readings.keys, configured.isEmpty ? isEmpty : [Es100HealthMetric.heart]);
    expect(methods, configured.isEmpty ? isEmpty : ['healthActivity', 'healthFrameCount']);
    expect(prepared, configured.isNotEmpty);
    expect(snapshot.samplesFor(Es100HealthMetric.calories), isEmpty);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/env/env.dart';
import 'package:omi/services/auth/hollamuse_auth.dart';
import 'package:omi/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    Env.overrideApiBaseUrl('https://api.hollamuse.example');
  });
  tearDown(Env.clearApiBaseUrlOverrideForTesting);

  test('SMS sign-in, restart, owner change and logout invalidate old snapshots', () async {
    var uid = 'hm_alice';
    final client = MockClient((request) async {
      expect(request.url.host, 'api.hollamuse.example');
      if (request.url.path.endsWith('/logout') || request.url.path.endsWith('/session')) {
        expect(request.headers['Authorization'], 'Bearer hm1_$uid');
      }
      return http.Response(
          jsonEncode({
            'uid': uid,
            'provider': 'sms',
            'token': 'hm1_$uid',
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
          200);
    });
    final first = HollamuseAuth(client: client);
    await first.sendCode('13800000000');
    await first.login(phone: '13800000000', code: '000000');
    final restored = HollamuseAuth(client: client);
    expect(await restored.restore(), 'hm1_hm_alice');
    final service = AuthService.forTesting(tokenGateway: restored);
    final alice = service.captureSessionSnapshot()!;
    expect(alice.ownerUid, uid);
    expect(await service.getIdToken(), 'hm1_hm_alice');
    await service.signOut();
    expect(service.isSessionSnapshotCurrent(alice), isFalse);
    expect(SharedPreferencesUtil().authToken, isEmpty);
    uid = 'hm_bob';
    await restored.login(phone: '13900000000', code: '111111');
    expect(service.captureSessionSnapshot()!.ownerUid, uid);
    expect(service.isSessionSnapshotCurrent(alice), isFalse);
    expect(SharedPreferencesUtil().uid, uid);
  });

  test('a development pairing cannot restore a release login', () async {
    final prefs = SharedPreferencesUtil();
    prefs.uid = 'hm_local';
    prefs.authToken = 'hm1_paired';
    final gateway = HollamuseAuth(client: MockClient((_) async => http.Response('{"provider":"development"}', 200)));
    expect(await gateway.restore(), isNull);
    expect(prefs.uid, isEmpty);
    expect(prefs.authToken, isEmpty);
  });

  test('revoked session clears local identity', () async {
    final prefs = SharedPreferencesUtil();
    prefs.uid = 'hm_alice';
    prefs.authToken = 'hm1_revoked';
    final gateway = HollamuseAuth(client: MockClient((_) async => http.Response('{}', 401)));
    expect(await gateway.restore(), isNull);
    expect(prefs.uid, isEmpty);
    expect(prefs.authToken, isEmpty);
  });

  test('mainland authentication rejects an arbitrary override before sending', () async {
    Env.overrideApiBaseUrl('https://different.example');
    final gateway = HollamuseAuth(client: MockClient((_) async => fail('unexpected network request')));
    await expectLater(gateway.sendCode('13800000000'), throwsStateError);
  }, skip: !AppBrand.chinaRelease);
}

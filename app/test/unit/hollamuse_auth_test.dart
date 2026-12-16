import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:omi/services/hollamuse_session.dart';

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
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    Env.overrideApiBaseUrl('https://api.hollamuse.example');
  });
  tearDown(Env.clearApiBaseUrlOverrideForTesting);

  test('SMS sign-in, restart, owner change and logout invalidate old snapshots', () async {
    var uid = 'hm_alice';
    final center = HollaMuseSession(client: MockClient((request) async {
      expect(request.url.host, 'www.hollamuse.com');
      if (request.url.path == '/api/auth/mobile-link/revoke') {
        expect(jsonDecode(request.body)['refresh_token'], 'refresh');
        return http.Response('', 204);
      }
      expect(request.url.path, '/api/auth/mobile/login');
      expect(jsonDecode(request.body)['invite_code'], 'invite');
      return http.Response(
          jsonEncode({
            'account_id': uid.substring(3),
            'access_token': 'website',
            'refresh_token': 'refresh',
            'expires_in': 3600
          }),
          200,
          headers: {'content-type': 'application/json'});
    }));
    final client = MockClient((request) async {
      expect(request.url.host, 'api.hollamuse.example');
      if (request.url.path.endsWith('/center/exchange')) {
        expect(request.headers['Authorization'], 'Bearer website');
        expect(request.body, '{}');
      }
      if (request.url.path.endsWith('/logout') || request.url.path.endsWith('/session')) {
        expect(request.headers['Authorization'], 'Bearer hm1_$uid');
      }
      return http.Response(
          jsonEncode({
            'uid': uid,
            'provider': 'center',
            'account_id': uid.substring(3),
            'token': 'hm1_$uid',
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
          200);
    });
    final first = HollamuseAuth(client: client, center: center);
    await center.login('13800000000', '000000', 'v1', 'invite');
    await first.connectCenter();
    final restored = HollamuseAuth(client: client, center: center);
    expect(await restored.restore(), 'hm1_hm_alice');
    final service = AuthService.forTesting(tokenGateway: restored);
    final alice = service.captureSessionSnapshot()!;
    expect(alice.ownerUid, uid);
    expect(await service.getIdToken(), 'hm1_hm_alice');
    await service.signOut();
    expect(service.isSessionSnapshotCurrent(alice), isFalse);
    expect(SharedPreferencesUtil().authToken, isEmpty);
    expect(await center.saved(), isNull);
    uid = 'hm_bob';
    await center.login('13900000000', '111111', 'v1', 'invite');
    await restored.connectCenter();
    expect(service.captureSessionSnapshot()!.ownerUid, uid);
    expect(service.isSessionSnapshotCurrent(alice), isFalse);
    expect(SharedPreferencesUtil().uid, uid);
  });

  test('Password sign-in uses website ID and rejects a mismatched business owner', () async {
    final center = HollaMuseSession(client: MockClient((request) async {
      expect(request.url.path, '/api/users/login');
      expect(request.headers['Origin'], 'https://www.hollamuse.com');
      return http.Response('{"user":{"id":10086},"token":"website"}', 200,
          headers: {'content-type': 'application/json', 'set-cookie': 'auth_refresh=test; HttpOnly'});
    }));
    final step = await center.passwordLogin('test', 'fixture');
    expect(step.completed, isTrue);
    expect((await center.saved())?['account_id'], '10086');
    final gateway = HollamuseAuth(
        center: center,
        client: MockClient((request) async {
          expect(request.body, '{}');
          return http.Response('{"provider":"center","account_id":"10086","uid":"hm_other","token":"hm1_test"}', 200);
        }));
    await expectLater(gateway.connectCenter(), throwsStateError);
    expect(gateway.currentUser, isNull);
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
    SharedPreferencesUtil().authToken = 'hm1_example';
    Env.overrideApiBaseUrl('https://different.example');
    final gateway = HollamuseAuth(client: MockClient((_) async => fail('unexpected network request')));
    await expectLater(gateway.restore(), throwsStateError);
  }, skip: !AppBrand.chinaRelease);
}

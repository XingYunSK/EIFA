import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:omi/backend/http/api/es100.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final channelCalls = <(String, Object?)>[];
  bool isConnected = false;
  String connectedAddress = '15:2A:35:4B:5E:66';
  String cloudOwner = 'user-a';
  bool throwOnWipe = false;

  setUp(() async {
    channelCalls.clear();
    isConnected = false;
    connectedAddress = '15:2A:35:4B:5E:66';
    cloudOwner = 'user-a';
    throwOnWipe = false;
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      es100Channel,
      (call) async {
        channelCalls.add((call.method, call.arguments));
        switch (call.method) {
          case 'connect':
            isConnected = true;
            return null;
          case 'disconnect':
            isConnected = false;
            return null;
          case 'current':
            if (!isConnected) return {'connected': false};
            return {
              'connected': true,
              'id': 'ios-band-1',
              'name': 'ES100',
              'address': connectedAddress,
            };
          case 'wipeRecordings':
            if (throwOnWipe) {
              throw PlatformException(code: 'wipe_blocked', message: '手环正在录音中，请先停止录音后再清空');
            }
            return {'deleted': 3, 'total': 3};
          case 'battery':
            return 88;
          default:
            return null;
        }
      },
    );

    Es100DeviceApi.testCallOverride = ({
      required String url,
      required String method,
      required String body,
      required Duration timeout,
    }) async {
      final uid = SharedPreferencesUtil().uid;
      if (url.endsWith('/claim') && method == 'POST') {
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final forceTransfer = decoded['force_transfer'] == true;
        final wipedRecordings = decoded['wiped_recordings'] == true;
        if (cloudOwner.isNotEmpty && cloudOwner != uid) {
          if (!forceTransfer) {
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'detail': {'code': 'bound_to_other_account', 'message': '这台手环已关联到其他账号'}
              })),
              409,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (!wipedRecordings) {
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'detail': {'code': 'wipe_required_before_transfer', 'message': '换绑前请先清空手环内的录音'}
              })),
              400,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          cloudOwner = uid;
          return http.Response(
            jsonEncode({'hardware_id': '152a354b5e66', 'bound': true, 'transferred': true}),
            200,
          );
        }
        cloudOwner = uid;
        return http.Response(
          jsonEncode({'hardware_id': '152a354b5e66', 'bound': true, 'transferred': false}),
          200,
        );
      }
      if (url.endsWith('/unbind') && method == 'POST') {
        if (cloudOwner == uid) cloudOwner = '';
        return http.Response(jsonEncode({'hardware_id': '152a354b5e66', 'unbound': true}), 200);
      }
      if (method == 'GET') {
        final status = cloudOwner.isEmpty
            ? 'unbound'
            : cloudOwner == uid
                ? 'owned'
                : 'bound_to_other';
        return http.Response(jsonEncode({'hardware_id': '152a354b5e66', 'status': status}), 200);
      }
      return http.Response('{}', 404);
    };
  });

  tearDown(() {
    Es100DeviceApi.testCallOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(es100Channel, null);
  });

  test('isolates paired ES100 per account and restores original account pairing on switch back', () async {
    SharedPreferencesUtil().uid = 'user-a';
    await pairEs100('ios-band-1');
    expect(pairedEs100.value, 'ios-band-1');
    expect(await hasSavedEs100Pairing('user-a'), isTrue);

    SharedPreferencesUtil().uid = 'user-b';
    await loadPairedEs100();
    expect(pairedEs100.value, isNull);
    expect(await hasSavedEs100Pairing('user-b'), isFalse);

    SharedPreferencesUtil().uid = 'user-a';
    await loadPairedEs100();
    expect(pairedEs100.value, 'ios-band-1');
  });

  test('unpairEs100 releases foreign pairing without deadlocking and keeps cloud unbind for owner', () async {
    SharedPreferences.setMockInitialValues({
      es100PairedDeviceKey: 'ios-band-1',
      '${es100OwnerKeyPrefix}ios-band-1': 'user-a',
      '${es100HardwareKeyPrefix}ios-band-1': '152a354b5e66',
      'uid': 'user-b',
    });
    await SharedPreferencesUtil.init();

    await unpairEs100('ios-band-1');
    expect(pairedEs100.value, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(es100PairedDeviceKey), isNull);
    // Foreign account cannot revoke owner's local ownership marker or cloud lock.
    expect(prefs.getString('${es100OwnerKeyPrefix}ios-band-1'), 'user-a');
    expect(cloudOwner, 'user-a');

    // When actual owner unpairs, both local and cloud bindings are cleared.
    SharedPreferencesUtil().uid = 'user-a';
    await unpairEs100('ios-band-1');
    expect(prefs.getString('${es100OwnerKeyPrefix}ios-band-1'), isNull);
    expect(cloudOwner, isEmpty);
  });

  test('pairEs100 blocks on cloud conflict and wipeAndRebindEs100 wipes hardware before transfer', () async {
    // Band belongs to user-a on cloud (no local ownership recorded on this second phone yet).
    SharedPreferencesUtil().uid = 'user-b';
    await expectLater(
      () => pairEs100('ios-band-1'),
      throwsA(isA<Es100BoundToOtherAccountException>()),
    );
    expect(pairedEs100.value, isNull);

    // If hardware wipe fails (e.g. recording in progress), transfer MUST NOT happen.
    throwOnWipe = true;
    await expectLater(
      () => wipeAndRebindEs100('ios-band-1'),
      throwsA(isA<PlatformException>()),
    );
    expect(cloudOwner, 'user-a');

    // Wipe succeeds -> cloud transfer succeeds -> local ownership moves to user-b.
    throwOnWipe = false;
    final result = await wipeAndRebindEs100('ios-band-1');
    expect(result.deletedRecordings, 3);
    expect(cloudOwner, 'user-b');
    expect(pairedEs100.value, 'ios-band-1');
    expect(channelCalls.any((c) => c.$1 == 'wipeRecordings'), isTrue);
  });
}

import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:omi/services/auth/hollamuse_auth.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/utils/logger.dart';

const es100Channel = MethodChannel('com.omi/es100');
const es100PairedDeviceKey = 'es100.connected';

final _events = StreamController<MethodCall>.broadcast();
final _pairedEs100 = ValueNotifier<String?>(null);
ValueListenable<String?> get pairedEs100 => _pairedEs100;

enum Es100LinkState { unknown, disconnected, connecting, connected }

final _linkState = ValueNotifier(Es100LinkState.unknown);
ValueListenable<Es100LinkState> get es100LinkState => _linkState;
final _firmwareVersion = ValueNotifier<String?>(null);
ValueListenable<String?> get es100FirmwareVersion => _firmwareVersion;
String? _connectingId;
int _linkRevision = 0;

@visibleForTesting
void setEs100TestState({String? paired, Es100LinkState? linkState, String? firmware}) {
  if (paired != null) _pairedEs100.value = paired;
  if (linkState != null) _linkState.value = linkState;
  _firmwareVersion.value = firmware;
}

typedef Es100BatteryReading = ({String owner, String device, int percent, DateTime readAt});
final _batteryReading = ValueNotifier<Es100BatteryReading?>(null);
ValueListenable<Es100BatteryReading?> get es100BatteryReading => _batteryReading;
int? es100BatteryPercentFor(String? deviceId) {
  final reading = _batteryReading.value;
  if (_linkState.value != Es100LinkState.connected ||
      reading == null ||
      reading.device != deviceId ||
      reading.owner != SharedPreferencesUtil().uid) {
    return null;
  }
  return reading.percent;
}

final _batteryRequests = <(String, String, int), Future<int>>{};
int _batteryConnection = 0;

void _setLinkState(Es100LinkState state) {
  if (state != Es100LinkState.connected && _linkState.value == Es100LinkState.connected) {
    _batteryConnection++;
    _batteryReading.value = null;
  }
  _linkState.value = state;
}

Future<int> readEs100Battery(String id) {
  final owner = SharedPreferencesUtil().uid;
  final connection = _batteryConnection;
  final key = (owner, id, connection);
  bool current() => owner == SharedPreferencesUtil().uid && connection == _batteryConnection;
  return _batteryRequests.putIfAbsent(
    key,
    () => runEs100Operation(() async {
      await checkEs100Owner(id, owner);
      if (!current()) throw StateError('ES100 connection changed');
      final cached = _batteryReading.value;
      if (cached != null &&
          cached.owner == owner &&
          cached.device == id &&
          DateTime.now().difference(cached.readAt) < const Duration(minutes: 2)) {
        return cached.percent;
      }
      final percent = await es100Channel.invokeMethod<int>('battery', {'id': id}).timeout(const Duration(seconds: 8));
      if (!current()) throw StateError('ES100 connection changed');
      if (percent == null || percent < 0 || percent > 100) throw const FormatException('Invalid ES100 battery level');
      if (pairedEs100.value == id) {
        _batteryReading.value = (owner: owner, device: id, percent: percent, readAt: DateTime.now());
      }
      return percent;
    }).whenComplete(() => _batteryRequests.remove(key)),
  );
}

bool es100DiscoveryOpen = false;
Future<void> _operations = Future.value();
final _connectionAttempts = <(String, String), Future<bool>>{};

typedef Es100DirectorySnapshot = ({String owner, String device, DateTime readAt, List<Map> files});
final _recordingDirectory = ValueNotifier<Es100DirectorySnapshot?>(null);
ValueListenable<Es100DirectorySnapshot?> get es100RecordingDirectory => _recordingDirectory;

/// The vendor SDK uses one connection and one recording-transfer callback.
Future<T> runEs100Operation<T>(Future<T> Function() action) {
  final next = _operations.then((_) => action());
  _operations = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
  return next;
}

String _ownerKey(String id) => 'es100.owner.$id';

Future<bool> ownsEs100(String id, String owner) async =>
    owner.isNotEmpty && (await SharedPreferences.getInstance()).getString(_ownerKey(id)) == owner;

class BandConflict implements Exception {
  final String device;
  final String owner;
  BandConflict(this.device, this.owner);
  @override
  String toString() => '手环已关联其他账号，请用原账号在设备设置中解绑。';

  Future<int> appeal() async {
    final result = await HollamuseAuth.instance.band('appeal', device, owner);
    return result['ticket'] as int;
  }
}

String es100Digest(String address) {
  final value = address.trim().toLowerCase().replaceFirst(RegExp(r'^0x'), '').replaceAll(RegExp(r'[:\s-]'), '');
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(value) || value == '000000000000' || value == 'ffffffffffff') {
    throw StateError('未能读取手环硬件地址，请唤醒手环后重试');
  }
  return sha256.convert(utf8.encode('es100:$value')).toString();
}

Future<String> _hardwareKey(String id) async {
  final current = await es100Channel.invokeMapMethod<String, dynamic>('current');
  if (current?['connected'] != true || current?['id'] != id) throw StateError('手环已断开，请重新连接');
  try {
    return es100Digest(current?['address'] as String? ?? '');
  } on StateError {
    // UTE can report a connected peripheral before it populates addressStr.
    final address = await es100Channel.invokeMethod<String>('hardwareAddress', {'id': id});
    return es100Digest(address ?? '');
  }
}

Future<int> _serverBand(String action, String key, String owner, {String? previous}) async {
  try {
    final response = await HollamuseAuth.instance.band(action, key, owner, previous: previous);
    return action == 'release' ? 0 : response['since'] as int;
  } on HollamuseAuthException catch (error) {
    if (error.status == 409) throw BandConflict(key, owner);
    if (error.status == 403) throw StateError('请使用原账号解绑这台手环');
    if (error.status == 404) throw StateError('请在添加设备中重新绑定手环');
    if (error.status == 401) throw StateError('请重新登录');
    throw StateError('手环核验失败，请稍后重试 (${error.status})');
  }
}

Future<int> verifyEs100Access(String id, {String? expectedOwner}) async {
  if (!HollamuseAuth.enabled) return 0;
  final owner = expectedOwner ?? SharedPreferencesUtil().uid;
  if (!await ownsEs100(id, owner)) throw StateError('请先绑定手环');
  final key = await _hardwareKey(id);
  final since = await _serverBand('check', key, owner);
  if (key != await _hardwareKey(id) || owner != SharedPreferencesUtil().uid) throw StateError('手环或账号已切换');
  return since;
}

Future<void> checkEs100Owner(String id, String owner) async {
  final boundOwner = (await SharedPreferences.getInstance()).getString(_ownerKey(id));
  if (owner.isEmpty || owner != SharedPreferencesUtil().uid) throw StateError('请先登录');
  if (boundOwner != null && boundOwner != owner) throw StateError('这台手环已关联到其他账号');
}

Future<void> loadPairedEs100() async {
  final prefs = await SharedPreferences.getInstance();
  final id = prefs.getString(es100PairedDeviceKey);
  final foreign = HollamuseAuth.enabled && id != null && prefs.getString(_ownerKey(id)) != SharedPreferencesUtil().uid;
  await _setPairedEs100(foreign ? null : id);
}

Future<void> _setPairedEs100(String? id) async {
  if (_pairedEs100.value != id) {
    _firmwareVersion.value = null;
    _setLinkState(Es100LinkState.unknown);
    _pairedEs100.value = id;
  }
  await refreshEs100LinkState();
}

bool _eventsBound = false;
Stream<MethodCall> get es100Events {
  _bindEventsIfNeeded();
  return _events.stream;
}

void _bindEventsIfNeeded() {
  if (_eventsBound) return;
  _eventsBound = true;
  es100Channel.setMethodCallHandler((event) async {
    if (event.method == 'connection' || event.method == 'bluetooth') {
      unawaited(refreshEs100LinkState());
    }
    _events.add(event);
  });
}

Future<void> refreshEs100LinkState() async {
  final id = pairedEs100.value;
  final revision = ++_linkRevision;
  if (id == null) return;
  _bindEventsIfNeeded();
  var state = Es100LinkState.unknown;
  try {
    final connected = await isEs100Connected(id).timeout(const Duration(seconds: 2));
    state = connected ? Es100LinkState.connected : Es100LinkState.disconnected;
  } catch (error) {
    Logger.debug('ES100 status unavailable: ${error.runtimeType}');
  }
  if (revision != _linkRevision) return;
  _setLinkState(state != Es100LinkState.connected && _connectingId == id ? Es100LinkState.connecting : state);
  if (state == Es100LinkState.connected) unawaited(_refreshBattery(id));
}

Future<void> _refreshBattery(String id) async {
  try {
    await readEs100Battery(id);
  } catch (error) {
    Logger.debug('ES100 battery unavailable: ${error.runtimeType}');
  }
}

Future<bool> isEs100Connected(String id) async {
  final current = await es100Channel.invokeMapMethod<String, dynamic>('current');
  final connected = current?['connected'] == true && current?['id'] == id;
  if (connected) {
    final fw = (current?['firmware'] as String?)?.trim();
    if (fw != null && fw.isNotEmpty) _firmwareVersion.value = fw;
  }
  return connected;
}

Future<List<Map>> readEs100Directory(String id, {required String owner}) async {
  await checkEs100Owner(id, owner);
  final since = await verifyEs100Access(id, expectedOwner: owner);
  final rows = await es100Channel.invokeListMethod<dynamic>('files', {'id': id}).timeout(const Duration(seconds: 12));
  if (rows == null) throw StateError('手环没有返回录音列表');
  if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止同步');
  final files = List<Map>.unmodifiable(rows
      .where((row) => since == 0 || (row['session'] is int && row['session'] >= since))
      .map((row) => Map.unmodifiable(row as Map)));
  _recordingDirectory.value = (owner: owner, device: id, readAt: DateTime.now(), files: files);
  return files;
}

Future<void> pairEs100(String id, {bool reconnectOnly = false, bool claim = false}) async {
  final owner = SharedPreferencesUtil().uid;
  if (owner.isEmpty) throw StateError('请先登录');
  if (!claim || !HollamuseAuth.enabled) await checkEs100Owner(id, owner);
  final connected = await _connectEs100(id, owner, reconnectOnly: reconnectOnly);
  if (reconnectOnly) {
    if (connected && HollamuseAuth.enabled) {
      await runEs100Operation(() async {
        try {
          await verifyEs100Access(id, expectedOwner: owner);
        } on BandConflict {
          await es100Channel.invokeMethod<void>('disconnect', {'id': id});
          if (owner == SharedPreferencesUtil().uid) await _setPairedEs100(null);
          rethrow;
        }
      });
    }
    return;
  }
  // An automatic attempt can yield to discovery before it starts scanning.
  if (!connected) await _connectEs100(id, owner, reconnectOnly: false);
  return runEs100Operation(() async {
    if (!claim || !HollamuseAuth.enabled) await checkEs100Owner(id, owner);
    if (!await isEs100Connected(id)) throw StateError('手环连接已断开，请重试');
    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止连接');
    final prefs = await SharedPreferences.getInstance();
    if (owner != SharedPreferencesUtil().uid) return;
    if (HollamuseAuth.enabled) {
      try {
        final key = await _hardwareKey(id);
        final previous = prefs.getString(_ownerKey(id));
        await _serverBand(claim ? 'bind' : 'check', key, owner,
            previous: claim && previous != owner && !prefs.containsKey('es100.hardware.$id') ? previous : null);
        if (owner != SharedPreferencesUtil().uid || key != await _hardwareKey(id)) throw StateError('手环或账号已切换');
        if (!await prefs.setString('es100.hardware.$id', key)) throw StateError('未能保存手环信息');
      } catch (_) {
        await es100Channel.invokeMethod<void>('disconnect', {'id': id});
        rethrow;
      }
    }
    if (owner != SharedPreferencesUtil().uid) return;
    if (!await prefs.setString(_ownerKey(id), owner)) throw StateError('未能保存手环的账号关联');
    if (owner != SharedPreferencesUtil().uid) return;
    if (!await prefs.setString(es100PairedDeviceKey, id)) throw StateError('未能保存手环配对记录');
    if (owner == SharedPreferencesUtil().uid) await _setPairedEs100(id);
  });
}

/// Forgets the band for this phone: drops the pairing and account link, then disconnects. The
/// recordings already copied to the phone stay in the sync queue.
Future<void> unpairEs100(String id) => runEs100Operation(() => _releaseEs100(id));

Future<void> _releaseEs100(String id) async {
  final prefs = await SharedPreferences.getInstance();
  final owner = SharedPreferencesUtil().uid;
  await checkEs100Owner(id, owner);
  if (HollamuseAuth.enabled) {
    final key = prefs.getString('es100.hardware.$id');
    if (key != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
      await _serverBand('release', key, owner);
    }
    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换');
    await prefs.remove('es100.hardware.$id');
  }
  if (prefs.getString(es100PairedDeviceKey) == id) await prefs.remove(es100PairedDeviceKey);
  await prefs.remove(_ownerKey(id));
  ++_linkRevision;
  _connectingId = null;
  if (_recordingDirectory.value?.device == id) _recordingDirectory.value = null;
  _setLinkState(Es100LinkState.unknown);
  _pairedEs100.value = null;
  try {
    await es100Channel.invokeMethod<void>('disconnect', {'id': id}).timeout(const Duration(seconds: 5));
  } catch (error) {
    Logger.debug('ES100 disconnect after unpair failed: ${error.runtimeType}');
  }
}

Future<bool> _connectEs100(String id, String owner, {required bool reconnectOnly}) {
  final key = (owner, id);
  return _connectionAttempts.putIfAbsent(
    key,
    () => runEs100Operation(() async {
      if (reconnectOnly || !HollamuseAuth.enabled) await checkEs100Owner(id, owner);
      if (await isEs100Connected(id)) return true;
      if (reconnectOnly && (!await ownsEs100(id, owner) || es100DiscoveryOpen || pairedEs100.value != id)) {
        return false;
      }
      if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止连接');
      _connectingId = id;
      if (pairedEs100.value == id) {
        ++_linkRevision;
        _setLinkState(Es100LinkState.connecting);
      }
      try {
        await es100Channel
            .invokeMethod<void>('connect', {'id': id, 'reconnect': reconnectOnly}).timeout(const Duration(seconds: 85));
        return true;
      } finally {
        _connectingId = null;
        await refreshEs100LinkState();
      }
    }).whenComplete(() {
      _connectionAttempts.remove(key);
    }),
  );
}

String? es100ConnectionMessage(PlatformException error) => switch (error.code) {
      'device_not_seen' => '未搜到手环，请唤醒手环并靠近 iPhone 后重试',
      'connection_timeout' => '已搜到手环，但连接超时，请重试',
      'es100_connect_failed' => error.message ?? '手环连接失败，请重试',
      _ => null,
    };

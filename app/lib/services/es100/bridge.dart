import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';
import 'package:omi/utils/logger.dart';

const es100Channel = MethodChannel('com.omi/es100');
const es100PairedDeviceKey = 'es100.connected';
const es100OwnerKeyPrefix = 'es100.owner.';

final _events = StreamController<MethodCall>.broadcast();
final _pairedEs100 = ValueNotifier<String?>(null);
ValueListenable<String?> get pairedEs100 => _pairedEs100;

enum Es100LinkState { unknown, disconnected, connecting, connected }

final _linkState = ValueNotifier(Es100LinkState.unknown);
ValueListenable<Es100LinkState> get es100LinkState => _linkState;
String? _connectingId;
int _linkRevision = 0;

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

Future<int> readEs100Battery(String id, {bool force = false}) {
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
      if (!force &&
          cached != null &&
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

String _ownerKey(String id) => '$es100OwnerKeyPrefix$id';

Future<bool> ownsEs100(String id, String owner) async =>
    owner.isNotEmpty && (await SharedPreferences.getInstance()).getString(_ownerKey(id)) == owner;

Future<bool> hasSavedEs100Pairing(String owner) async {
  if (owner.isEmpty) return false;
  final prefs = await SharedPreferences.getInstance();
  final id = prefs.getString(es100PairedDeviceKey);
  return id != null && id.isNotEmpty && prefs.getString(_ownerKey(id)) == owner;
}

bool _canReplaceDevelopmentBinding(String? boundOwner, String owner) =>
    Env.usesHollaMuseGateway &&
    Env.profile == AppEnvironmentProfile.localDev &&
    owner.startsWith('hm_') &&
    boundOwner == 'local-dev-user';

Future<bool> hasEs100DevelopmentBinding(String id, String owner) async {
  final boundOwner = (await SharedPreferences.getInstance()).getString(_ownerKey(id));
  return owner == SharedPreferencesUtil().uid && _canReplaceDevelopmentBinding(boundOwner, owner);
}

Future<void> checkEs100Owner(String id, String owner, {bool replaceDevelopmentBinding = false}) async {
  final boundOwner = (await SharedPreferences.getInstance()).getString(_ownerKey(id));
  if (owner.isEmpty || owner != SharedPreferencesUtil().uid) throw StateError('请先登录');
  if (boundOwner != null &&
      boundOwner != owner &&
      !(replaceDevelopmentBinding && _canReplaceDevelopmentBinding(boundOwner, owner))) {
    throw StateError('这台手环已关联到其他账号');
  }
}

Future<void> loadPairedEs100() async {
  final prefs = await SharedPreferences.getInstance();
  await _setPairedEs100(prefs.getString(es100PairedDeviceKey));
}

Future<void> _setPairedEs100(String? id) async {
  if (_pairedEs100.value != id) {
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
  return current?['connected'] == true && current?['id'] == id;
}

Future<List<Map>> readEs100Directory(String id, {required String owner}) async {
  await checkEs100Owner(id, owner);
  final rows = await es100Channel.invokeListMethod<dynamic>('files', {'id': id}).timeout(const Duration(seconds: 12));
  if (rows == null) throw StateError('手环没有返回录音列表');
  if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止同步');
  final files = List<Map>.unmodifiable(rows.map((row) => Map.unmodifiable(row as Map)));
  _recordingDirectory.value = (owner: owner, device: id, readAt: DateTime.now(), files: files);
  return files;
}

Future<void> pairEs100(String id, {bool reconnectOnly = false, String? replaceDevelopmentBindingForOwner}) async {
  final owner = replaceDevelopmentBindingForOwner ?? SharedPreferencesUtil().uid;
  final replaceDevelopmentBinding = !reconnectOnly && replaceDevelopmentBindingForOwner != null;
  await checkEs100Owner(id, owner, replaceDevelopmentBinding: replaceDevelopmentBinding);
  final connected = await _connectEs100(id, owner,
      reconnectOnly: reconnectOnly, replaceDevelopmentBinding: replaceDevelopmentBinding);
  if (reconnectOnly) return;
  // An automatic attempt can yield to discovery before it starts scanning.
  if (!connected) {
    await _connectEs100(id, owner, reconnectOnly: false, replaceDevelopmentBinding: replaceDevelopmentBinding);
  }
  return runEs100Operation(() async {
    await checkEs100Owner(id, owner, replaceDevelopmentBinding: replaceDevelopmentBinding);
    if (!await isEs100Connected(id)) throw StateError('手环连接已断开，请重试');
    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止连接');
    final prefs = await SharedPreferences.getInstance();
    if (owner != SharedPreferencesUtil().uid) return;
    if (!await prefs.setString(_ownerKey(id), owner)) throw StateError('未能保存手环的账号关联');
    if (owner != SharedPreferencesUtil().uid) return;
    if (!await prefs.setString(es100PairedDeviceKey, id)) throw StateError('未能保存手环配对记录');
    if (owner == SharedPreferencesUtil().uid) await _setPairedEs100(id);
  });
}

/// Forgets the band for this phone: drops the pairing and account link, then disconnects. The
/// recordings already copied to the phone stay in the sync queue.
Future<void> unpairEs100(String id) async {
  await checkEs100Owner(id, SharedPreferencesUtil().uid);
  final prefs = await SharedPreferences.getInstance();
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

Future<bool> _connectEs100(String id, String owner,
    {required bool reconnectOnly, required bool replaceDevelopmentBinding}) {
  final key = (owner, id);
  return _connectionAttempts.putIfAbsent(
    key,
    () => runEs100Operation(() async {
      await checkEs100Owner(id, owner, replaceDevelopmentBinding: replaceDevelopmentBinding);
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

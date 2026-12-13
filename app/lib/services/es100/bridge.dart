import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omi/backend/http/api/es100.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/env/env.dart';
import 'package:omi/env/environment_profile.dart';
import 'package:omi/utils/logger.dart';

const es100Channel = MethodChannel('com.omi/es100');
const es100PairedDeviceKey = 'es100.connected';
const es100OwnerKeyPrefix = 'es100.owner.';
const es100HardwareKeyPrefix = 'es100.hardware.';
const _es100BoundToOtherAccountMessage = '这台手环已关联到其他账号';

final _events = StreamController<MethodCall>.broadcast();
final _pairedEs100 = ValueNotifier<String?>(null);
ValueListenable<String?> get pairedEs100 => _pairedEs100;

enum Es100LinkState { unknown, disconnected, connecting, connected }

final _linkState = ValueNotifier(Es100LinkState.unknown);
ValueListenable<Es100LinkState> get es100LinkState => _linkState;
final _lastError = ValueNotifier<String?>(null);
ValueListenable<String?> get es100LastError => _lastError;
String? _connectingId;
int _linkRevision = 0;

final _hardwareAddresses = <String, String>{};
final _cloudStatusCache = <(String, String), ({Es100CloudDeviceStatus status, DateTime checkedAt})>{};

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

class Es100WipeRebindResult {
  const Es100WipeRebindResult({required this.deletedRecordings});

  final int deletedRecordings;
}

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
String _hardwareKey(String id) => '$es100HardwareKeyPrefix$id';
String _pairedDeviceKeyForOwner(String owner) => '$es100PairedDeviceKey.$owner';

String? _normalizeHardwareId(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  final macCandidate = trimmed.replaceAll(':', '').replaceAll('-', '');
  if (RegExp(r'^[0-9a-f]{12}$').hasMatch(macCandidate)) return macCandidate;
  final safe = trimmed.replaceAll(RegExp(r'[^a-z0-9_-]'), '');
  return safe.length >= 4 ? safe : null;
}

void _recordHardwareAddressFromMap(Map<Object?, Object?>? data) {
  if (data == null) return;
  final id = data['id'];
  final rawAddress = data['address'];
  if (id is! String || id.isEmpty || rawAddress is! String) return;
  final normalized = _normalizeHardwareId(rawAddress);
  if (normalized != null) _hardwareAddresses[id] = normalized;
}

Future<String> resolveEs100HardwareId(String id, {SharedPreferences? prefs}) async {
  final cached = _hardwareAddresses[id];
  if (cached != null && cached.isNotEmpty) return cached;
  try {
    final current = await es100Channel.invokeMapMethod<String, dynamic>('current').timeout(const Duration(seconds: 2));
    _recordHardwareAddressFromMap(current);
    final live = _hardwareAddresses[id];
    if (live != null && live.isNotEmpty) return live;
  } catch (_) {}
  final resolvedPrefs = prefs ?? await SharedPreferences.getInstance();
  final persisted = resolvedPrefs.getString(_hardwareKey(id));
  if (persisted != null && persisted.isNotEmpty) {
    _hardwareAddresses[id] = persisted;
    return persisted;
  }
  return _normalizeHardwareId(id) ?? id;
}

String? _savedPairedIdForOwner(SharedPreferences prefs, String owner) {
  if (owner.isEmpty) return null;
  final perOwner = prefs.getString(_pairedDeviceKeyForOwner(owner));
  if (perOwner != null && perOwner.isNotEmpty && prefs.getString(_ownerKey(perOwner)) == owner) {
    return perOwner;
  }
  final globalId = prefs.getString(es100PairedDeviceKey);
  if (globalId != null && globalId.isNotEmpty && prefs.getString(_ownerKey(globalId)) == owner) {
    return globalId;
  }
  return null;
}

Future<bool> ownsEs100(String id, String owner) async =>
    owner.isNotEmpty && (await SharedPreferences.getInstance()).getString(_ownerKey(id)) == owner;

Future<bool> hasSavedEs100Pairing(String owner) async {
  if (owner.isEmpty) return false;
  final prefs = await SharedPreferences.getInstance();
  return _savedPairedIdForOwner(prefs, owner) != null;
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

Future<bool> hasEs100OtherAccountBinding(String id, String owner) async {
  if (owner.isEmpty) return false;
  final prefs = await SharedPreferences.getInstance();
  final boundOwner = prefs.getString(_ownerKey(id));
  if (boundOwner != null && boundOwner != owner && !_canReplaceDevelopmentBinding(boundOwner, owner)) {
    return true;
  }
  final hardwareId = _hardwareAddresses[id] ?? prefs.getString(_hardwareKey(id));
  if (hardwareId != null && hardwareId.isNotEmpty) {
    final status = await Es100DeviceApi.getDeviceStatus(hardwareId: hardwareId);
    if (status == Es100CloudDeviceStatus.boundToOther) return true;
  }
  return false;
}

Future<void> checkEs100Owner(String id, String owner, {bool replaceDevelopmentBinding = false}) async {
  final prefs = await SharedPreferences.getInstance();
  final boundOwner = prefs.getString(_ownerKey(id));
  if (owner.isEmpty || owner != SharedPreferencesUtil().uid) throw StateError('请先登录');
  if (boundOwner != null &&
      boundOwner != owner &&
      !(replaceDevelopmentBinding && _canReplaceDevelopmentBinding(boundOwner, owner))) {
    _lastError.value = _es100BoundToOtherAccountMessage;
    throw Es100BoundToOtherAccountException(
      hardwareId: _hardwareAddresses[id] ?? prefs.getString(_hardwareKey(id)) ?? id,
    );
  }
  _lastError.value = null;
}

Future<void> loadPairedEs100() async {
  final prefs = await SharedPreferences.getInstance();
  final owner = SharedPreferencesUtil().uid;
  final scopedId = _savedPairedIdForOwner(prefs, owner);
  if (scopedId == null) {
    _lastError.value = null;
    if (_recordingDirectory.value?.owner != owner) _recordingDirectory.value = null;
    await _setPairedEs100(null);
    unawaited(_disconnectForeignConnectionIfNeeded(null));
    return;
  }
  await _setPairedEs100(scopedId);
}

Future<void> _disconnectForeignConnectionIfNeeded(String? allowedId) async {
  try {
    final current = await es100Channel.invokeMapMethod<String, dynamic>('current').timeout(const Duration(seconds: 2));
    if (current?['connected'] == true) {
      final liveId = current?['id'] as String?;
      if (liveId != null && liveId.isNotEmpty && liveId != allowedId) {
        await es100Channel.invokeMethod<void>('disconnect', {'id': liveId}).timeout(const Duration(seconds: 3));
      }
    }
  } catch (_) {}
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
    if ((event.method == 'discovered' || event.method == 'connection') && event.arguments is Map) {
      _recordHardwareAddressFromMap(event.arguments as Map);
    }
    if (event.method == 'connection' || event.method == 'bluetooth') {
      unawaited(refreshEs100LinkState());
    }
    _events.add(event);
  });
}

Future<void> _checkCloudOwnershipForActiveLink(String id, String owner) async {
  if (owner.isEmpty || !Es100DeviceApi.isConfigured) return;
  final prefs = await SharedPreferences.getInstance();
  final hardwareId = _hardwareAddresses[id] ?? prefs.getString(_hardwareKey(id));
  if (hardwareId == null || hardwareId.isEmpty) return;

  final cacheKey = (owner, hardwareId);
  final cached = _cloudStatusCache[cacheKey];
  if (cached != null && DateTime.now().difference(cached.checkedAt) < const Duration(minutes: 2)) {
    if (cached.status == Es100CloudDeviceStatus.boundToOther) {
      _lastError.value = _es100BoundToOtherAccountMessage;
    }
    return;
  }

  final status = await Es100DeviceApi.getDeviceStatus(hardwareId: hardwareId);
  if (status == null || SharedPreferencesUtil().uid != owner || pairedEs100.value != id) return;
  _cloudStatusCache[cacheKey] = (status: status, checkedAt: DateTime.now());
  if (status == Es100CloudDeviceStatus.boundToOther) {
    _lastError.value = _es100BoundToOtherAccountMessage;
    if (_recordingDirectory.value?.device == id) _recordingDirectory.value = null;
    try {
      await es100Channel.invokeMethod<void>('disconnect', {'id': id}).timeout(const Duration(seconds: 3));
    } catch (_) {}
  } else if (_lastError.value == _es100BoundToOtherAccountMessage) {
    _lastError.value = null;
  }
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
  final owner = SharedPreferencesUtil().uid;
  try {
    await checkEs100Owner(id, owner);
  } catch (_) {}
  if (revision != _linkRevision) return;
  _setLinkState(state != Es100LinkState.connected && _connectingId == id ? Es100LinkState.connecting : state);
  if (state == Es100LinkState.connected) {
    unawaited(_refreshBattery(id));
    unawaited(_checkCloudOwnershipForActiveLink(id, owner));
  }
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
  _recordHardwareAddressFromMap(current);
  return current?['connected'] == true && current?['id'] == id;
}

Future<void> disconnectEs100(String id) async {
  try {
    await es100Channel.invokeMethod<void>('disconnect', {'id': id}).timeout(const Duration(seconds: 5));
  } catch (error) {
    Logger.debug('ES100 disconnect failed: ${error.runtimeType}');
  }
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

Future<void> _persistLocalOwnership(SharedPreferences prefs, String id, String owner, String hardwareId) async {
  final previousOwner = prefs.getString(_ownerKey(id));
  if (previousOwner != null && previousOwner != owner) {
    if (prefs.getString(_pairedDeviceKeyForOwner(previousOwner)) == id) {
      await prefs.remove(_pairedDeviceKeyForOwner(previousOwner));
    }
  }
  if (!await prefs.setString(_ownerKey(id), owner)) throw StateError('未能保存手环的账号关联');
  await prefs.setString(_hardwareKey(id), hardwareId);
  if (!await prefs.setString(_pairedDeviceKeyForOwner(owner), id)) throw StateError('未能保存手环配对记录');
  if (!await prefs.setString(es100PairedDeviceKey, id)) throw StateError('未能保存手环配对记录');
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
    final hardwareId = await resolveEs100HardwareId(id, prefs: prefs);
    try {
      await Es100DeviceApi.claimDevice(
        hardwareId: hardwareId,
        forceTransfer: false,
        wipedRecordings: false,
        localDeviceId: id,
      );
      _cloudStatusCache[(owner, hardwareId)] = (status: Es100CloudDeviceStatus.owned, checkedAt: DateTime.now());
    } on Es100BoundToOtherAccountException {
      _cloudStatusCache[(owner, hardwareId)] = (status: Es100CloudDeviceStatus.boundToOther, checkedAt: DateTime.now());
      _lastError.value = _es100BoundToOtherAccountMessage;
      rethrow;
    }

    if (owner != SharedPreferencesUtil().uid) return;
    await _persistLocalOwnership(prefs, id, owner, hardwareId);
    _lastError.value = null;
    if (owner == SharedPreferencesUtil().uid) await _setPairedEs100(id);
  });
}

Future<Es100WipeRebindResult> wipeAndRebindEs100(String id, {void Function(String stage)? onStage}) async {
  final owner = SharedPreferencesUtil().uid;
  if (owner.isEmpty) throw StateError('请先登录');

  onStage?.call('正在连接手环…');
  final connected = await _connectEs100Unchecked(id, owner);
  if (!connected || !await isEs100Connected(id)) {
    throw StateError('手环连接已断开，请重试');
  }
  if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止换绑');

  return runEs100Operation(() async {
    if (!await isEs100Connected(id)) throw StateError('手环连接已断开，请重试');
    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止换绑');

    final prefs = await SharedPreferences.getInstance();
    final hardwareId = await resolveEs100HardwareId(id, prefs: prefs);

    onStage?.call('正在清空手环内未同步的录音…');
    final wipeResult = await es100Channel
        .invokeMapMethod<String, dynamic>('wipeRecordings', {'id': id})
        .timeout(const Duration(seconds: 45));
    final deleted = (wipeResult?['deleted'] as num?)?.toInt() ?? 0;

    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止换绑');
    onStage?.call('正在重新绑定到当前账号…');
    await Es100DeviceApi.claimDevice(
      hardwareId: hardwareId,
      forceTransfer: true,
      wipedRecordings: true,
      localDeviceId: id,
    );
    _cloudStatusCache[(owner, hardwareId)] = (status: Es100CloudDeviceStatus.owned, checkedAt: DateTime.now());

    if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止换绑');
    await _persistLocalOwnership(prefs, id, owner, hardwareId);
    if (_recordingDirectory.value?.device == id) _recordingDirectory.value = null;
    _lastError.value = null;
    await _setPairedEs100(id);
    return Es100WipeRebindResult(deletedRecordings: deleted);
  });
}

/// Forgets the band for this phone/account: drops the pairing and disconnects without deadlocking on foreign bindings.
Future<void> unpairEs100(String id) async {
  final owner = SharedPreferencesUtil().uid;
  final prefs = await SharedPreferences.getInstance();
  final boundOwner = prefs.getString(_ownerKey(id));
  final isCurrentOwner = owner.isNotEmpty && boundOwner == owner;

  if (isCurrentOwner) {
    final hardwareId = await resolveEs100HardwareId(id, prefs: prefs);
    try {
      await Es100DeviceApi.unbindDevice(hardwareId: hardwareId);
      _cloudStatusCache.remove((owner, hardwareId));
    } catch (error) {
      Logger.debug('ES100 cloud unbind deferred: ${error.runtimeType}');
    }
    await prefs.remove(_ownerKey(id));
  }

  if (prefs.getString(es100PairedDeviceKey) == id) await prefs.remove(es100PairedDeviceKey);
  if (owner.isNotEmpty && prefs.getString(_pairedDeviceKeyForOwner(owner)) == id) {
    await prefs.remove(_pairedDeviceKeyForOwner(owner));
  }

  ++_linkRevision;
  _connectingId = null;
  if (_recordingDirectory.value?.device == id) _recordingDirectory.value = null;
  _lastError.value = null;
  _setLinkState(Es100LinkState.unknown);
  _pairedEs100.value = null;
  await disconnectEs100(id);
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

Future<bool> _connectEs100Unchecked(String id, String owner) {
  final key = ('wipe:$owner', id);
  return _connectionAttempts.putIfAbsent(
    key,
    () => runEs100Operation(() async {
      if (await isEs100Connected(id)) return true;
      if (owner != SharedPreferencesUtil().uid) throw StateError('账号已切换，已停止连接');
      _connectingId = id;
      try {
        await es100Channel
            .invokeMethod<void>('connect', {'id': id, 'reconnect': false}).timeout(const Duration(seconds: 85));
        return true;
      } finally {
        _connectingId = null;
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
      'wipe_blocked' => error.message ?? '手环暂不允许清空录音，请稍后重试',
      _ => null,
    };

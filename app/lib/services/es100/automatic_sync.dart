import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/recording_sync.dart';
import 'package:omi/services/wals/recording_transfer_coordinator.dart';
import 'package:omi/utils/logger.dart';

// UTERecordMgr.h: list requests can go unanswered while recording or in USB mode.
const _recordIdle = 1;

final _autoSyncChanges = ValueNotifier(0);
final _autoSyncValues = <String, bool>{};
Listenable get es100AutoSyncChanges => _autoSyncChanges;

String _autoSyncKey(String owner) => 'es100.autoSyncRecordings.$owner';

bool es100AutoSyncEnabled(String owner) =>
    _autoSyncValues[owner] ?? SharedPreferencesUtil().getBool(_autoSyncKey(owner), defaultValue: true);

Future<bool> setEs100AutoSyncEnabled(String owner, bool value) async {
  final prefs = SharedPreferencesUtil();
  if (owner.isEmpty || owner != prefs.uid) return false;
  final previous = _autoSyncValues.putIfAbsent(owner, () => es100AutoSyncEnabled(owner));
  if (value == previous) return true;
  if (!await prefs.saveBool(_autoSyncKey(owner), value)) return false;
  _autoSyncValues[owner] = value;
  _autoSyncChanges.value++;
  return true;
}

class Es100AutomaticSync {
  Es100AutomaticSync({required this.owner});

  final String owner;
  StreamSubscription<MethodCall>? _events;
  Timer? _scheduled;
  bool _foreground = false;
  bool _disposed = false;
  bool _running = false;
  bool _requested = false;
  String? _recordingDevice;
  int _recordingRevision = 0;
  int _importRevision = 0;
  late bool _importEnabled = es100AutoSyncEnabled(owner);

  bool get _active =>
      !_disposed &&
      _foreground &&
      owner.isNotEmpty &&
      SharedPreferencesUtil().uid == owner &&
      SharedPreferencesUtil().allowsAiProcessing;

  Future<void> start({required bool foreground}) async {
    _importEnabled = es100AutoSyncEnabled(owner);
    es100AutoSyncChanges.addListener(_onAutoSyncChanged);
    _events = es100Events.listen(_onEvent);
    pairedEs100.addListener(_request);
    es100Downloads.addListener(_onDirectoryChanged);
    _foreground = foreground;
    try {
      await loadPairedEs100();
      _request();
    } catch (error) {
      Logger.debug('ES100 could not load its pairing: ${error.runtimeType}');
    }
  }

  void setForeground(bool value) {
    _foreground = value;
    if (value) {
      unawaited(refreshEs100LinkState());
      // Recording events can be missed while iOS suspends the app.
      _recordingDevice = null;
      _request();
    } else {
      _scheduled?.cancel();
    }
  }

  void _onEvent(MethodCall event) {
    if (event.arguments case final Map data when data['id'] == pairedEs100.value && data['id'] != null) {
      if (event.method == 'connection') {
        if (data['status'] == 4 || data['status'] == 5) return;
        _recordingDevice = null;
        if (data['connected'] == true) {
          if (!_running) _request();
        } else if (!_running) {
          _request(const Duration(seconds: 5));
        }
      } else if (event.method == 'recording') {
        _recordingRevision++;
        _recordingDevice = data['active'] == true ? data['id'] as String : null;
        if (data['active'] == false && data['saved'] == true) _request();
      }
    }
  }

  void _onDirectoryChanged() {
    final directory = es100Downloads.value;
    if (_importEnabled && !_running && directory?.owner == owner && directory!.files.isNotEmpty) _request();
  }

  void _onAutoSyncChanged() {
    final enabled = es100AutoSyncEnabled(owner);
    if (_importEnabled == enabled) return;
    _importEnabled = enabled;
    _importRevision++;
    if (enabled) _request();
  }

  void _request([Duration delay = const Duration(milliseconds: 700)]) {
    if (!_active || pairedEs100.value == null) return;
    _requested = true;
    if (_running) return;
    _scheduled?.cancel();
    _scheduled = Timer(delay, () => unawaited(_sync()));
  }

  Future<void> _sync() async {
    final id = pairedEs100.value;
    if (!_active || id == null || _running) return;
    _running = true;
    _requested = false;
    final importRevision = _importRevision;
    bool stillPaired() => _active && pairedEs100.value == id;
    bool importAllowed() => _importEnabled && _importRevision == importRevision && stillPaired() && !es100DiscoveryOpen;
    bool canImport() => importAllowed() && _recordingDevice != id;
    var poll = false;
    try {
      if (!stillPaired() || !await ownsEs100(id, owner)) return;
      poll = true;
      if (es100DiscoveryOpen) return;
      if (!await isEs100Connected(id)) {
        if (!stillPaired()) return;
        await pairEs100(id, reconnectOnly: true);
      }
      if (!importAllowed()) return;
      final files = await runEs100Operation(() async {
        if (!importAllowed() || !await isEs100Connected(id) || !importAllowed()) return null;
        final recordingRevision = _recordingRevision;
        try {
          final status = await es100Channel.invokeMethod<int>('status', {'id': id}).timeout(const Duration(seconds: 5));
          if (status != _recordIdle) return null;
          if (recordingRevision == _recordingRevision) _recordingDevice = null;
        } on TimeoutException {
          // The file-list request has its own deadline. Only a real list permits import.
          Logger.debug('ES100 record status timed out');
        } on PlatformException catch (error) {
          if (error.code != 'unsupported') rethrow;
        }
        return canImport() ? readEs100Files(id, owner: owner) : null;
      });
      if (files == null) return;
      for (final row in files) {
        if (!canImport()) break;
        if (row case {'session': final int session, 'type': final int type, 'size': final int size}) {
          final started = es100CaptureTime(session);
          if (started == null) continue;
          try {
            final wals = await runEs100Operation(() async {
              if (!canImport()) return null;
              return importEs100Recording(
                owner: owner,
                device: id,
                session: session,
                type: type,
                size: size,
                started: started,
                progress: (_) {},
                canContinue: canImport,
              );
            });
            if (wals != null && wals.isNotEmpty && SharedPreferencesUtil().uid == owner) {
              unawaited(RecordingTransferCoordinator.instance.wake(WakeTrigger.foregrounded));
            }
          } on FormatException catch (error) {
            Logger.debug('ES100 recording format for session $session ($size bytes): ${error.message}');
          } on PlatformException catch (error) {
            Logger.debug('ES100 recording read failed for session $session ($size bytes): ${error.code}');
            if (!const {'read_failed', 'short_read', 'timeout'}.contains(error.code)) rethrow;
          }
        }
      }
    } catch (error) {
      Logger.debug('ES100 automatic sync deferred: ${error is PlatformException ? error.code : error.runtimeType}');
    } finally {
      _running = false;
      if (_requested) {
        _request();
      } else if (poll) {
        _request(const Duration(seconds: 30));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _scheduled?.cancel();
    es100AutoSyncChanges.removeListener(_onAutoSyncChanged);
    pairedEs100.removeListener(_request);
    es100Downloads.removeListener(_onDirectoryChanged);
    unawaited(_events?.cancel());
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/providers/sync_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/device_preferences.dart';
import 'package:omi/services/es100/recording_sync.dart';
import 'package:omi/ui/feedback/omi_dialogs.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/ui/components/omi_spinner.dart';
import 'package:omi/ui/components/omi_nav_buttons.dart';
import 'package:omi/ui/format/omi_date_format.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/utils/audio/wav_bytes.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/logger.dart';

class Es100DevicePage extends StatefulWidget {
  const Es100DevicePage({super.key, required this.deviceId});

  final String deviceId;
  @override
  State<Es100DevicePage> createState() => _Es100DevicePageState();
}

class _Es100DevicePageState extends State<Es100DevicePage> {
  String? connectedId, message;
  Map device = {};
  bool busy = false;
  bool connecting = false;
  int? battery;
  bool loadingBattery = false;
  bool batteryUnavailable = false;
  int? activeSession;
  int connectionRevision = 0;
  Es100DevicePreferences? devicePreferences;
  bool loadingDevicePreferences = false;
  int? screenDuration;
  bool screenDurationUnsupported = false;
  String? screenDurationError;
  String? storageSummary, storageError;
  bool storageUnsupported = false;
  String? dndSummary, dndError;
  bool dndUnsupported = false;
  late final StreamSubscription<MethodCall> events;
  @override
  void initState() {
    super.initState();
    events = es100Events.listen(onEvent);
    unawaited(connectAndReadPreferences());
  }

  Future<void> connectAndReadPreferences() async {
    await run(connect);
    if (mounted && connectedId != null && devicePreferences == null) await readDevicePreferences();
  }

  Future<void> connect() async {
    if (await refreshConnection() || !mounted) return;
    await pairEs100(widget.deviceId);
    if (mounted && connectedId == null && !await refreshConnection()) {
      throw StateError('手环已断开，请重试');
    }
  }

  Future<bool> refreshConnection() async {
    final revision = connectionRevision;
    final current = await es100Channel.invokeMapMethod<String, dynamic>('current').timeout(const Duration(seconds: 5));
    if (!mounted || revision != connectionRevision) return connectedId == widget.deviceId;
    if (current == null || current['connected'] != true || current['id'] != widget.deviceId) return false;
    await onEvent(MethodCall('connection', current));
    return true;
  }

  Future<void> onEvent(MethodCall event) async {
    if (!mounted) return;
    final data = Map.from(event.arguments as Map);
    if (event.method == 'bluetooth') {
      final status = data['status'];
      setState(() => message = switch (status) {
            0 => '正在搜索 ES100',
            1 => '请打开 iPhone 蓝牙',
            4 => '请在 iPhone 设置中允许此 App 使用蓝牙',
            _ => '蓝牙状态：$status',
          });
    } else if (event.method == 'connection') {
      if (data['connected'] == true && data['id'] != widget.deviceId) return;
      if (data['connected'] == true && connectedId == widget.deviceId) {
        setState(() => device = {...device, ...data});
        return;
      }
      connectionRevision++;
      setState(() {
        battery = data['connected'] == true ? es100BatteryPercentFor(widget.deviceId) : null;
        loadingBattery = false;
        batteryUnavailable = false;
        device = data;
        devicePreferences = null;
        screenDuration = null;
        screenDurationUnsupported = false;
        screenDurationError = null;
        storageSummary = null;
        storageError = null;
        storageUnsupported = false;
        dndSummary = null;
        dndError = null;
        dndUnsupported = false;
        connectedId = data['connected'] == true ? data['id'] as String? : null;
        final status = data['status'];
        final error = data['error'];
        connecting = status == 4 || status == 5;
        message = switch (status) {
          -1 => '手环配对检查失败',
          1 => '手环已断开',
          2 => '手环连接失败',
          3 => '连接超时，请重新搜索手环后再试',
          4 => '正在连接 ES100…',
          5 => '正在断开 ES100…',
          _ => null,
        };
        if (error != null) {
          message = [if (message != null) message, "$error (${data['errorCode']})"].join(' · ');
        }
        if (connectedId == null) activeSession = null;
      });
      if (connectedId != null) {
        unawaited(readBattery());
        if (!busy) unawaited(readDevicePreferences());
      }
    } else if (event.method == 'recording' && data['id'] == connectedId && connectedId != null) {
      setState(() {
        activeSession = data['active'] == true ? data['session'] as int : null;
        if (data['saved'] == false) message = '手环未保存这段录音';
      });
    }
  }

  Future<T?> deviceMetric<T>(String method, [Map<String, Object> arguments = const {}]) =>
      es100Channel.invokeMethod<T>(method, {'id': widget.deviceId, ...arguments}).timeout(const Duration(seconds: 12));

  bool isSameConnection(int revision) => mounted && connectedId == widget.deviceId && connectionRevision == revision;

  Future<void> runDeviceSetting(Future<void> Function() action) async {
    final revision = connectionRevision;
    final l10n = context.l10n;
    await run(() async {
      setState(() => screenDurationError = null);
      try {
        await action();
      } on Exception catch (error) {
        if (!isSameConnection(revision)) return;
        final unsupported = error is PlatformException && error.code == 'unsupported';
        setState(() {
          screenDurationUnsupported = unsupported;
          screenDurationError = deviceCommandError(l10n, error, unsupported);
        });
      } on StateError {
        if (isSameConnection(revision)) setState(() => screenDurationError = l10n.failedTryAgain);
      }
    });
  }

  String deviceCommandError(AppLocalizations l10n, Exception error, bool unsupported) {
    if (unsupported) return l10n.es100CommandUnsupported;
    if (error is PlatformException && error.details is int) return '${l10n.failedTryAgain} (${error.details})';
    return l10n.failedTryAgain;
  }

  Future<void> readStorage() async {
    final revision = connectionRevision;
    final l10n = context.l10n;
    await run(() async {
      setState(() {
        storageSummary = null;
        storageError = null;
      });
      try {
        final result = await runEs100Operation(() async {
          if (!isSameConnection(revision)) return null;
          return deviceMetric<Map<Object?, Object?>>('storage');
        });
        if (!isSameConnection(revision)) return;
        if (result case {'totalKB': final int total, 'freeKB': final int free}
            when total > 0 && free >= 0 && free <= total) {
          final used = WavBytesUtil.formatBytes((total - free) * 1024);
          final capacity = WavBytesUtil.formatBytes(total * 1024);
          final remaining = WavBytesUtil.formatBytes(free * 1024);
          setState(() => storageSummary =
              '${l10n.deviceStorageUsedOfTotal(used, capacity)} · ${l10n.deviceStorageFree(remaining)}');
        } else {
          throw const FormatException('Invalid ES100 storage report');
        }
      } on Exception catch (error) {
        if (!isSameConnection(revision)) return;
        setState(() {
          storageUnsupported = error is PlatformException && error.code == 'unsupported';
          storageError = deviceCommandError(l10n, error, storageUnsupported);
        });
      }
    });
  }

  Future<void> readDoNotDisturb() async {
    final revision = connectionRevision;
    final l10n = context.l10n;
    await run(() async {
      setState(() {
        dndSummary = null;
        dndError = null;
      });
      try {
        final result = await runEs100Operation(() async {
          if (!isSameConnection(revision)) return null;
          return deviceMetric<Map<Object?, Object?>>('doNotDisturb');
        });
        if (!isSameConnection(revision)) return;
        if (result case {'allDay': final bool allDay, 'scheduled': final bool scheduled}) {
          final start = result['start'];
          final end = result['end'];
          if (scheduled && (!isClockTime(start) || !isClockTime(end))) {
            throw const FormatException('Invalid ES100 Do Not Disturb schedule');
          }
          setState(() => dndSummary = [
                if (allDay || !scheduled) allDay ? l10n.on : l10n.off,
                if (scheduled) '$start – $end',
              ].join(' · '));
        } else {
          throw const FormatException('Invalid ES100 Do Not Disturb state');
        }
      } on Exception catch (error) {
        if (!isSameConnection(revision)) return;
        setState(() {
          dndUnsupported = error is PlatformException && error.code == 'unsupported';
          dndError = deviceCommandError(l10n, error, dndUnsupported);
        });
      }
    });
  }

  bool isClockTime(Object? value) => value is String && RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(value);

  Future<void> readDevicePreferences({bool incomingCallsOnly = false}) async {
    if (connectedId == null || activeSession != null) return;
    final revision = connectionRevision;
    await run(() async {
      setState(() => loadingDevicePreferences = true);
      try {
        final preferences = await readEs100DevicePreferences(
          widget.deviceId,
          isCurrent: () => isSameConnection(revision) && activeSession == null,
          incomingCallsOnly: incomingCallsOnly,
        );
        if (!isSameConnection(revision) || activeSession != null) return;
        setState(() {
          if (!incomingCallsOnly || devicePreferences == null) {
            devicePreferences = preferences;
            return;
          }
          final current = devicePreferences!;
          current.incomingCalls = preferences.incomingCalls;
          current.errors.remove('incomingCalls');
          final error = preferences.errors['incomingCalls'];
          if (error != null) current.errors['incomingCalls'] = error;
        });
      } finally {
        if (mounted) setState(() => loadingDevicePreferences = false);
      }
    });
  }

  String? preferenceSwitch(bool? enabled) => switch (enabled) {
        true => context.l10n.on,
        false => context.l10n.off,
        null => null,
      };

  String? get alarmTimes {
    final alarms = devicePreferences?.alarms;
    if (alarms == null) return null;
    if (alarms.isEmpty) return context.l10n.off;
    final locale = MaterialLocalizations.of(context);
    return alarms.map((time) => locale.formatTimeOfDay(TimeOfDay(hour: time ~/ 60, minute: time % 60))).join(' · ');
  }

  Future<void> editScreenDuration() async {
    final revision = connectionRevision;
    final current = await deviceMetric<int>('screenDuration');
    if (!isSameConnection(revision)) return;
    if (current == null || current <= 0) throw const FormatException('Invalid ES100 screen duration');
    setState(() => screenDuration = current);

    final options = await deviceMetric<List<Object?>>('screenDurationOptions');
    if (!mounted || !isSameConnection(revision)) return;
    if (options == null || options.isEmpty) throw const FormatException('ES100 returned no screen duration options');
    final l10n = context.l10n;
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.es100ScreenOnDuration),
        children: [
          for (final seconds in options.cast<int>())
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, seconds),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(l10n.secondsCount(seconds)), if (seconds == current) const Icon(Icons.check)],
              ),
            ),
        ],
      ),
    );
    if (!isSameConnection(revision) || selected == null || selected == current) return;
    if (activeSession != null) throw StateError(l10n.failedTryAgain);
    setState(() => screenDuration = null);
    await deviceMetric<void>('setScreenDuration', {'seconds': selected});
    if (!isSameConnection(revision)) return;
    final actual = await deviceMetric<int>('screenDuration');
    if (!isSameConnection(revision)) return;
    if (actual != null && actual > 0) setState(() => screenDuration = actual);
    if (actual != selected) throw StateError(l10n.failedTryAgain);
  }

  Future<void> readBattery({bool force = false}) async {
    if (loadingBattery || connectedId == null || activeSession != null) return;
    final revision = connectionRevision;
    setState(() {
      loadingBattery = true;
      batteryUnavailable = false;
    });
    try {
      final value = await readEs100Battery(widget.deviceId, force: force);
      if (isSameConnection(revision)) setState(() => battery = value);
    } catch (error) {
      Logger.debug('ES100 device page battery read failed: $error');
      if (isSameConnection(revision)) {
        setState(() => batteryUnavailable = true);
      }
    } finally {
      if (isSameConnection(revision)) setState(() => loadingBattery = false);
    }
  }

  Future<void> run(Future<void> Function() action, {String? timeoutMessage}) async {
    if (busy || connecting || !mounted) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } on TimeoutException {
      if (mounted) setState(() => message = timeoutMessage ?? '手环没有及时回应，请重试');
    } on PlatformException catch (error) {
      if (mounted) setState(() => message = es100ConnectionMessage(error) ?? error.toString());
    } catch (error) {
      if (mounted) setState(() => message = error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> list() async {
    final revision = connectionRevision;
    final owner = SharedPreferencesUtil().uid;
    await runEs100Operation(() async {
      if (!isSameConnection(revision) || activeSession != null) return;
      await readEs100Files(widget.deviceId, owner: owner);
    });
  }

  String _fileTime(DateTime time) => OmiDateFormat.of(context).dateTime(time.toLocal(), includeSeconds: true);

  Future<void> download(Map file, {required String owner}) async {
    final id = connectedId!;
    await checkEs100Owner(id, owner);
    if (!mounted || id != connectedId) return;
    final session = file['session'] as int;
    // The device supplies a numeric session ID. Confirm the proposed capture time
    // before the WAL uploader can attach it to a historical conversation.
    final proposed = es100CaptureTime(session);
    if (proposed == null) throw StateError('无法确认这段录音的录制时间');
    final fileTime = _fileTime(proposed);
    final confirmed = await showOmiConfirm(
      context,
      title: '确认录制时间',
      message: '这段录音开始于 $fileTime？',
      confirmLabel: '确认同步',
    );
    if (confirmed != true || !mounted || id != connectedId) return;
    final sync = context.read<SyncProvider>();
    final wal = await runEs100Operation(() async {
      await checkEs100Owner(id, owner);
      if (!mounted || id != connectedId || !await isEs100Connected(id)) {
        throw StateError('手环已断开');
      }
      return importEs100Recording(
          owner: owner,
          device: id,
          session: session,
          type: file['type'],
          size: file['size'],
          started: proposed,
          progress: (bytes) {
            if (mounted) setState(() => message = '已下载 $bytes / ${file['size']} 字节');
          });
    });
    if (wal == null) {
      if (mounted) setState(() => message = '这段录音已导入，可在录音同步页查看进度');
      return;
    }
    if (mounted) setState(() => message = '已存手机，正在提交转写');
    await sync.syncWal(wal);
    if (mounted) setState(() => message = '已存手机，可在录音同步页查看进度');
  }

  @override
  void dispose() {
    unawaited(events.cancel());
    super.dispose();
  }

  Future<void> unpair() async {
    final confirmed = await showOmiConfirm(
      context,
      title: '解绑 ES100？',
      message: '解绑后手机不再自动连接这台手环。已存到手机的录音会继续同步。',
      confirmLabel: '解绑',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await run(() async {
      await unpairEs100(widget.deviceId);
      if (mounted) Navigator.of(context).pop();
    });
  }

  Widget _header() {
    final connected = connectedId != null;
    final canRetryBattery = connected && batteryUnavailable && !busy && !loadingBattery && activeSession == null;
    final status = connected
        ? context.l10n.connected
        : busy || connecting
            ? context.l10n.deviceConnecting
            : context.l10n.disconnected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.xs, OmiSpacing.md, OmiSpacing.xs, OmiSpacing.lg),
      child: Row(
        children: [
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [HmColors.card, HmColors.primarySoft],
              ),
              boxShadow: HmColors.cardShadow,
            ),
            child: Icon(Icons.watch_rounded, size: 56, color: connected ? HmColors.primary : HmColors.textTertiary),
          ),
          const SizedBox(width: OmiSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  switch (device['name']) { final String name when name.isNotEmpty => name, _ => 'ES100' },
                  style: HmType.pageTitle,
                ),
                const SizedBox(height: OmiSpacing.xs),
                Wrap(
                  spacing: OmiSpacing.sm,
                  runSpacing: OmiSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (connected)
                      Semantics(
                        label: context.l10n.batteryLevel,
                        button: canRetryBattery,
                        child: InkWell(
                          onTap: canRetryBattery ? () => readBattery(force: true) : null,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(
                              battery == null
                                  ? Icons.battery_unknown_rounded
                                  : battery! > 20
                                      ? Icons.battery_full_rounded
                                      : Icons.battery_alert_rounded,
                              size: 18,
                              color: battery == null
                                  ? HmColors.textTertiary
                                  : battery! <= 20
                                      ? HmColors.danger
                                      : HmColors.success,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              batteryUnavailable
                                  ? context.l10n.failedTryAgain
                                  : battery != null
                                      ? '$battery%'
                                      : context.l10n.loading,
                              style: HmType.secondary,
                            ),
                          ]),
                        ),
                      ),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.sensors_rounded,
                          size: 16, color: connected ? HmColors.success : HmColors.textTertiary),
                      const SizedBox(width: 4),
                      Text(status, style: HmType.secondary),
                    ]),
                  ],
                ),
                if (device['firmware'] case final String version when version.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('${context.l10n.firmware} $version', style: HmType.caption),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(String title, IconData icon, Color color, String? value, {String? method, VoidCallback? onTap}) {
    final error = method == null ? null : devicePreferences?.errors[method];
    final l10n = context.l10n;
    final unsupported = error is PlatformException && error.code == 'unsupported';
    final shown = loadingDevicePreferences && value == null
        ? l10n.loading
        : unsupported
            ? '${l10n.statusLabel} · ${l10n.unknown}'
            : error != null
                ? deviceCommandError(l10n, error, false)
                : value ?? l10n.unknown;
    return HmCard(
      margin: EdgeInsets.zero,
      onTap: onTap,
      semanticLabel: '$title $shown',
      child: Row(
        children: [
          HmIconBadge(icon: icon, color: color, size: 42, solid: true),
          const SizedBox(width: OmiSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: HmType.cardTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text(shown, style: HmType.secondary, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(List<Widget> tiles) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth < 320 || MediaQuery.textScalerOf(context).scale(16) > 22 ? 1 : 2;
          const gap = OmiSpacing.sm;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (final tile in tiles) SizedBox(width: width, child: tile)],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connected = connectedId != null;
    final idle = connected && !busy && activeSession == null;
    final callError = devicePreferences?.errors['incomingCalls'];
    final canRetryCalls =
        idle && callError != null && !(callError is PlatformException && callError.code == 'unsupported');
    return Scaffold(
      backgroundColor: HmColors.page,
      body: HmBackground(
        washHeight: 300,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(OmiSpacing.md, 0, OmiSpacing.md, OmiSpacing.xxl),
            children: [
              Row(
                children: [
                  const OmiBackButton(),
                  Expanded(child: Text(l10n.device, textAlign: TextAlign.center, style: HmType.section)),
                  HmCircleButton(
                    icon: Icons.refresh_rounded,
                    tooltip: l10n.refresh,
                    onTap: idle
                        ? () {
                            unawaited(readBattery(force: true));
                            unawaited(readDevicePreferences());
                          }
                        : null,
                  ),
                ],
              ),
              _header(),
              if (message != null)
                HmCard(
                  color: HmColors.primarySoft,
                  child: Row(children: [
                    if (busy || connecting) ...[
                      const OmiSpinner(size: OmiSpinnerSize.small),
                      const SizedBox(width: OmiSpacing.sm),
                    ],
                    Expanded(child: Text(message!, style: HmType.secondary.copyWith(color: HmColors.text))),
                  ]),
                ),
              if (!connected && !busy && !connecting)
                Padding(
                  padding: const EdgeInsets.only(bottom: OmiSpacing.md),
                  child: HmPrimaryButton(label: l10n.captureBannerTryReconnect, onPressed: connectAndReadPreferences),
                ),
              if (connected) ...[
                _grid([
                  _tile(
                      l10n.es100SmsAlerts, Icons.sms_rounded, HmColors.danger, preferenceSwitch(devicePreferences?.sms),
                      method: 'notificationTypes'),
                  _tile(l10n.es100Alarms, Icons.alarm_rounded, HmColors.warning, alarmTimes, method: 'alarms'),
                  _tile(l10n.es100CallAlerts, Icons.call_rounded, HmColors.steps,
                      preferenceSwitch(devicePreferences?.incomingCalls),
                      method: 'incomingCalls',
                      onTap: canRetryCalls ? () => unawaited(readDevicePreferences(incomingCallsOnly: true)) : null),
                  _tile(l10n.es100OtherAppAlerts, Icons.phone_iphone_rounded, HmColors.primary,
                      preferenceSwitch(devicePreferences?.otherApps),
                      method: 'notificationTypes'),
                  _tile(
                    l10n.es100DoNotDisturb,
                    Icons.do_not_disturb_on_rounded,
                    HmColors.sleep,
                    dndError ?? dndSummary ?? (dndUnsupported ? null : '点按读取'),
                    onTap: idle && !dndUnsupported ? readDoNotDisturb : null,
                  ),
                ]),
                const HmSectionTitle('其他'),
                HmGroup(children: [
                  HmRow(
                    key: const Key('es100_screen_on_duration'),
                    title: l10n.es100ScreenOnDuration,
                    icon: Icons.light_mode_rounded,
                    color: HmColors.bloodPressure,
                    subtitle: screenDurationError,
                    value: screenDuration == null ? null : l10n.secondsCount(screenDuration!),
                    onTap: idle && !screenDurationUnsupported ? () => runDeviceSetting(editScreenDuration) : null,
                  ),
                  if (device['recording'] == true)
                    HmRow(
                      key: const Key('es100_recording_storage'),
                      title: l10n.deviceStorageTitle,
                      icon: Icons.sd_storage_rounded,
                      color: HmColors.oxygen,
                      subtitle: storageError ?? storageSummary,
                      value: storageError == null && storageSummary == null ? l10n.refresh : null,
                      onTap: idle && !storageUnsupported ? readStorage : null,
                    ),
                  if (device['recording'] == true)
                    HmRow(
                      title: activeSession == null ? '开始手环录音' : '结束手环录音',
                      icon: activeSession == null ? Icons.fiber_manual_record_rounded : Icons.stop_rounded,
                      color: HmColors.danger,
                      onTap: busy
                          ? null
                          : () => run(() async {
                                final command = activeSession == null ? 'start' : 'stop';
                                final response = await runEs100Operation(() => es100Channel
                                    .invokeMapMethod<String, dynamic>(
                                        command, {'id': widget.deviceId}).timeout(const Duration(seconds: 12)));
                                if (command == 'start' && response?['result'] != 0) {
                                  throw StateError('手环返回 ${response?['result']}');
                                }
                                if (mounted) {
                                  setState(() {
                                    activeSession = command == 'start' ? (response?['session'] as int?) : null;
                                    if (response?['saved'] == 0) message = '手环未保存这段录音';
                                  });
                                }
                              }),
                    ),
                ]),
              ],
              ValueListenableBuilder<Es100DirectorySnapshot?>(
                valueListenable: es100RecordingDirectory,
                builder: (context, snapshot, _) {
                  final directory = snapshot != null &&
                          snapshot.owner == SharedPreferencesUtil().uid &&
                          snapshot.device == widget.deviceId
                      ? snapshot
                      : null;
                  final canRead = idle && device['recording'] == true;
                  final files = directory?.files.toList() ?? <Map>[];
                  files.sort((a, b) => (b['session'] as int).compareTo(a['session'] as int));
                  if (!connected && directory == null) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const HmSectionTitle('手环录音'),
                      HmGroup(children: [
                        HmRow(
                          title: directory == null ? '读取手环录音' : l10n.refresh,
                          icon: Icons.graphic_eq_rounded,
                          color: HmColors.primary,
                          subtitle: directory == null ? null : '上次读取 ${_fileTime(directory.readAt)}',
                          value: connected ? null : l10n.offline,
                          onTap: canRead ? () => run(list, timeoutMessage: '手环没有返回录音列表。请结束录音后重试。') : null,
                        ),
                        if (directory != null && files.isEmpty) HmRow(title: l10n.noRecordings),
                        if (directory != null)
                          for (final file in files) _recordingRow(file, owner: directory.owner, canRead: canRead),
                      ]),
                    ],
                  );
                },
              ),
              const SizedBox(height: OmiSpacing.xl),
              HmCard(
                key: const Key('es100_unpair'),
                onTap: busy ? null : unpair,
                semanticLabel: '解绑',
                child: SizedBox(
                  height: 24,
                  child: Center(
                    child: Text(context.l10n.unpair,
                        style: OmiType.callout.copyWith(fontWeight: FontWeight.w600, color: HmColors.danger)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recordingRow(Map file, {required String owner, required bool canRead}) {
    final session = file['session'] as int;
    final started = es100CaptureTime(session);
    final size = MaterialLocalizations.of(context).formatDecimal(file['size'] as int);
    return HmRow(
      title: started == null ? '录制时间待确认' : _fileTime(started),
      subtitle: '$size 字节 · #$session',
      trailing: canRead && started != null ? const Icon(Icons.download_rounded, color: HmColors.primary) : null,
      showChevron: false,
      onTap: canRead && started != null ? () => run(() => download(file, owner: owner)) : null,
    );
  }
}

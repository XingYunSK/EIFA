import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/home/device.dart';
import 'package:omi/pages/settings/apple_health_detail_page.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

/// The selected day and the ES100 readings read for it, shared by the Health tab and the detail
/// pages it opens so choosing a date on either one moves both.
class Es100HealthController extends ChangeNotifier {
  Es100HealthController() {
    _device = pairedEs100.value;
    pairedEs100.addListener(_deviceChanged);
    es100LinkState.addListener(refreshIfNeeded);
  }

  final _snapshots = <DateTime, ({Es100HealthSnapshot data, DateTime readAt})>{};
  final _owner = SharedPreferencesUtil().uid;
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  String? _device;
  bool _loading = false;
  bool _active = false;
  bool _disposed = false;
  Exception? _error;

  DateTime get day => _day;
  String? get device => _device;
  bool get loading => _loading;
  Exception? get error => _error;
  ({Es100HealthSnapshot data, DateTime readAt})? get record => _snapshots[_day];
  bool get connected => es100LinkState.value == Es100LinkState.connected;

  set active(bool value) {
    if (_active == value) return;
    _active = value;
    if (value) WidgetsBinding.instance.addPostFrameCallback((_) => refreshIfNeeded());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _deviceChanged() {
    _device = pairedEs100.value;
    _snapshots.clear();
    _error = null;
    _notify();
    refreshIfNeeded();
  }

  void refreshIfNeeded() {
    if (!_disposed && _active && !_snapshots.containsKey(_day) && _error == null) unawaited(refresh());
  }

  Future<void> refresh() async {
    final id = _device;
    final day = _day;
    if (_loading || id == null || !connected) return;
    bool current() =>
        !_disposed && _device == id && _owner == SharedPreferencesUtil().uid && _day == day && connected;
    _loading = true;
    _error = null;
    _notify();
    try {
      if (!await ownsEs100(id, _owner) || !current()) return;
      final snapshot = await readEs100Health(
        id,
        day: day,
        isCurrent: current,
        beforeRead: () async {
          if (!current()) throw const FormatException('ES100 health request ended');
          final status = await es100Channel.invokeMethod<int>('status', {'id': id}).timeout(const Duration(seconds: 5));
          // UTERecordMgr.h defines 1 as idle. Health reads share the SDK command queue.
          if (status != 1) throw PlatformException(code: 'es100_busy');
        },
      );
      if (current()) _snapshots[day] = (data: snapshot, readAt: DateTime.now());
    } on Exception catch (error) {
      if (current()) _error = error;
    } finally {
      if (!_disposed) {
        _loading = false;
        _notify();
        if (_day != day || _device != id) refreshIfNeeded();
      }
    }
  }

  Future<void> chooseDate(BuildContext context) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final date = await showDatePicker(
      context: context,
      // The band keeps about a week of history.
      firstDate: DateTime(today.year, today.month, today.day - 7),
      lastDate: today,
      initialDate: _day,
    );
    if (_disposed || date == null || _day == date) return;
    _day = date;
    _error = null;
    _notify();
    refreshIfNeeded();
  }

  @override
  void dispose() {
    _disposed = true;
    pairedEs100.removeListener(_deviceChanged);
    es100LinkState.removeListener(refreshIfNeeded);
    super.dispose();
  }
}

String hmLinkLabel(BuildContext context) {
  final l10n = context.l10n;
  return switch (es100LinkState.value) {
    Es100LinkState.connected => l10n.connected,
    Es100LinkState.connecting => l10n.deviceConnecting,
    Es100LinkState.disconnected => l10n.disconnected,
    Es100LinkState.unknown => l10n.unknown,
  };
}

Color hmLinkColor() => switch (es100LinkState.value) {
      Es100LinkState.connected => HmColors.success,
      Es100LinkState.connecting => HmColors.warning,
      _ => HmColors.textTertiary,
    };

/// Title of the selected day: "Today", or its date.
String hmDayTitle(BuildContext context, DateTime day) => DateUtils.isSameDay(day, DateTime.now())
    ? context.l10n.today
    : MaterialLocalizations.of(context).formatMediumDate(day);

class Es100HealthPage extends StatefulWidget {
  const Es100HealthPage({super.key, required this.active});

  final bool active;

  @override
  State<Es100HealthPage> createState() => _Es100HealthPageState();
}

class _Es100HealthPageState extends State<Es100HealthPage> {
  final _health = Es100HealthController();

  @override
  void initState() {
    super.initState();
    _health.active = widget.active;
  }

  @override
  void didUpdateWidget(covariant Es100HealthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _health.active = widget.active;
  }

  @override
  void dispose() {
    _health.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = MaterialLocalizations.of(context);
    return Scaffold(
      backgroundColor: HmColors.page,
      body: HmBackground(
        child: SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: Listenable.merge([_health, es100LinkState]),
            builder: (context, _) {
              final record = _health.record;
              final hasDevice = _health.device != null;
              return RefreshIndicator(
                color: HmColors.primary,
                onRefresh: _health.refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: OmiSpacing.xxl),
                  children: [
                    HmPageHeader(
                      title: hmDayTitle(context, _health.day),
                      subtitle: record == null
                          ? locale.formatFullDate(_health.day)
                          : '${l10n.refresh} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(record.readAt))}',
                      actions: [
                        if (hasDevice)
                          HmStatusPill(
                            label: hmLinkLabel(context),
                            color: hmLinkColor(),
                            onTap: () => routeToPage(context, const ConnectedDevice()),
                          ),
                        HmCircleButton(
                          icon: Icons.calendar_month_rounded,
                          tooltip: l10n.date,
                          onTap: () => _health.chooseDate(context),
                        ),
                      ],
                    ),
                    if (_health.loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: OmiSpacing.lg, vertical: OmiSpacing.xxs),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          color: HmColors.primary,
                          backgroundColor: HmColors.primarySoft,
                          borderRadius: BorderRadius.all(Radius.circular(2)),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!hasDevice || (!_health.connected && record == null))
                            HmConnectCard(
                              title: hasDevice ? context.l10n.deviceDisconnectedTitle('ES100') : l10n.connectDevice,
                              subtitle: '连接 ES100 手环后查看活动、睡眠和心率',
                              onTap: () => routeToPage(context, const ConnectedDevice()),
                            ),
                          if (_health.error != null)
                            HmCard(
                              child: OmiErrorState(message: l10n.failedTryAgain, onRetry: _health.refresh),
                            ),
                          Es100HealthDashboard(
                            snapshot: record?.data,
                            day: _health.day,
                            loading: _health.loading,
                            onOpen: (page) => Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => Es100HealthDetailPage(controller: _health, page: page),
                            )),
                          ),
                          const SizedBox(height: OmiSpacing.xs),
                          HmGroup(children: [
                            HmRow(
                              title: 'Apple Health',
                              icon: Icons.favorite_rounded,
                              color: HmColors.heart,
                              onTap: () => routeToPage(context, const AppleHealthDetailPage()),
                            ),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The prompt shown in place of data while no band is connected.
class HmConnectCard extends StatelessWidget {
  const HmConnectCard({super.key, required this.title, required this.subtitle, required this.onTap});

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => HmCard(
        onTap: onTap,
        child: Row(
          children: [
            const HmIconBadge(icon: Icons.watch_rounded, color: HmColors.primary, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: HmType.cardTitle),
                  const SizedBox(height: 2),
                  Text(subtitle, style: HmType.secondary),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary),
          ],
        ),
      );
}

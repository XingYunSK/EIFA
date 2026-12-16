import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/http/api_result.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/env/env.dart';
import 'package:omi/pages/chat/chat_route.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/conversations/day_conversations_page.dart';
import 'package:omi/pages/es100/device_page.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_charts.dart';
import 'package:omi/pages/home/device.dart';
import 'package:omi/pages/settings/apple_health_detail_page.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/conversations/capture_groups.dart';
import 'package:omi/utils/conversations/conversation_title.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/logger.dart';
import 'package:omi/utils/other/temp.dart';

Future<void> editEs100ActivityGoals(BuildContext context, Es100HealthController health) async {
  final chinese = Localizations.localeOf(context).languageCode == 'zh';
  final labels = chinese ? ['步数', '消耗（千卡）', '活动分钟'] : ['Steps', 'Calories (kcal)', 'Active minutes'];
  final enabled = [Es100HealthMetric.steps.enabled, Es100HealthMetric.calories.enabled, es100ActiveMinutesEnabled];
  final current = health.goals;
  final values = [current.steps, current.calories, current.minutes];
  final form = GlobalKey<FormState>();
  final selected = await showOmiSheet<Es100ActivityGoals>(
    context: context,
    title: chinese ? '每日健康目标' : 'Daily activity goals',
    builder: (sheetContext) => Form(
      key: form,
      child: Padding(
        padding: const EdgeInsets.only(bottom: OmiSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, label) in labels.indexed)
              if (enabled[index])
                TextFormField(
                  initialValue: '${values[index]}',
                  decoration: InputDecoration(labelText: label),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  validator: (value) => (int.tryParse(value ?? '') ?? 0) > 0
                      ? null
                      : (chinese ? '请输入大于 0 的数字' : 'Enter a number greater than 0'),
                  onSaved: (value) => values[index] = int.parse(value!),
                ),
            const SizedBox(height: OmiSpacing.md),
            OmiButton(
              label: context.l10n.save,
              expand: true,
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                Navigator.pop(sheetContext, (steps: values[0], calories: values[1], minutes: values[2]));
              },
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || selected == null) return;
  if (!await health.saveGoals(selected) && context.mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
}

/// Shares the in-memory day snapshots and pending BLE reads across routes for one account.
class Es100HealthSession {
  Es100HealthController? _controller;

  Es100HealthController get controller {
    if (_controller case final current? when current._owner == SharedPreferencesUtil().uid) return current;
    _controller?.dispose();
    return _controller = Es100HealthController();
  }

  void dispose() => _controller?.dispose();
}

/// Owns the selected health date, day snapshots and reads from the connected band.
class Es100HealthController extends ChangeNotifier {
  Es100HealthController() {
    final saved = SharedPreferencesUtil().getEs100ActivityGoals(_owner);
    if (saved != null) _goals = (steps: saved[0], calories: saved[1], minutes: saved[2]);
    _device = pairedEs100.value;
    pairedEs100.addListener(_deviceChanged);
    es100LinkState.addListener(_linkChanged);
    _recordingEvents = es100Events.listen(_onRecordingEvent);
  }

  final _snapshots = <DateTime, ({Es100HealthSnapshot data, DateTime readAt})>{};
  final _errors = <DateTime, Exception>{};
  final _busyRetried = <DateTime>{};
  Timer? _busyRetryTimer;
  late final StreamSubscription<MethodCall> _recordingEvents;
  final _owner = SharedPreferencesUtil().uid;
  Es100ActivityGoals _goals = defaultEs100ActivityGoals;
  Es100ActivityGoals get goals => _goals;

  Future<bool> saveGoals(Es100ActivityGoals goals) async {
    final saved =
        await SharedPreferencesUtil().saveEs100ActivityGoals(_owner, [goals.steps, goals.calories, goals.minutes]);
    if (saved) {
      _goals = goals;
      _notify();
    }
    return saved;
  }

  DateTime _day = DateUtils.dateOnly(DateTime.now());
  String? _device;
  final _pending = <DateTime, Future<void>>{};
  Future<void> _queue = Future.value();
  int _requestRevision = 0;
  bool _active = false;
  bool _disposed = false;

  DateTime get day => _day;
  String? get device => _device;
  bool get loading => loadingFor(_day);
  Exception? get error => errorFor(_day);
  bool loadingFor(DateTime date) => _pending.containsKey(DateUtils.dateOnly(date));
  Exception? errorFor(DateTime date) => _errors[DateUtils.dateOnly(date)];
  ({Es100HealthSnapshot data, DateTime readAt})? get record => recordFor(_day);
  ({Es100HealthSnapshot data, DateTime readAt})? recordFor(DateTime date) =>
      _owner == SharedPreferencesUtil().uid ? _snapshots[DateUtils.dateOnly(date)] : null;
  bool get connected => es100LinkState.value == Es100LinkState.connected;

  static DateTimeRange? recordingWindow(ServerConversation conversation) {
    final start = conversation.startedAt?.toLocal();
    if (start == null) return null;
    final end = conversation.recordedEnd ??
        conversation.finishedAt ??
        conversation.transcriptSegments.fold<DateTime?>(null, (latest, segment) {
          if (!segment.end.isFinite || segment.end < 0) return latest;
          final candidate = start.add(Duration(milliseconds: (segment.end * 1000).round()));
          return latest == null || candidate.isAfter(latest) ? candidate : latest;
        });
    if (end == null || !end.isAfter(start)) return null;
    // Health samples and the detail player's wall clock are both mapped from
    // startedAt. Keep the sample window on that same recording clock so
    // silence before the first transcript segment does not discard readings.
    return DateTimeRange(start: start, end: end.toLocal());
  }

  List<Es100HealthSample> samplesDuring(ServerConversation conversation, Es100HealthMetric metric) {
    final window = recordingWindow(conversation);
    if (window == null || window.start == window.end) return const [];
    final from = window.start.millisecondsSinceEpoch / 1000;
    final to = window.end.millisecondsSinceEpoch / 1000;
    return [
      for (final entry in _snapshots.keys)
        for (final sample in recordFor(entry)?.data.samplesFor(metric) ?? const <Es100HealthSample>[])
          if (sample.timestamp >= from && sample.timestamp <= to) sample,
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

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
    _requestRevision++;
    _busyRetryTimer?.cancel();
    _busyRetried.clear();
    _snapshots.clear();
    _errors.clear();
    _pending.clear();
    _notify();
    refreshIfNeeded();
  }

  void _linkChanged() {
    // A read from the previous link can finish after a fast reconnect.
    _requestRevision++;
    _busyRetryTimer?.cancel();
    _busyRetried.clear();
    _pending.clear();
    if (connected) {
      _errors.clear();
      if (_active) unawaited(refreshDay(DateTime.now()));
    }
    _notify();
    refreshIfNeeded();
  }

  void _onRecordingEvent(MethodCall event) {
    if (!connected || event.method != 'recording') return;
    if (event.arguments case {'id': final String id, 'active': false} when id == _device) {
      final deferred = [
        for (final entry in _errors.entries)
          if (entry.value case PlatformException(code: 'es100_busy')) entry.key,
      ];
      for (final day in deferred) {
        unawaited(refreshDay(day));
      }
      if (_active) {
        final endedAt = DateTime.now();
        final pending = _pending[DateUtils.dateOnly(endedAt)] ?? Future<void>.value();
        unawaited(pending.then((_) {
          if (!_disposed && _active && id == _device) ensureDay(endedAt, through: endedAt);
        }));
      }
    }
  }

  void refreshIfNeeded() {
    if (_disposed || !_active) return;
    ensureDay(_day);
    ensureDay(DateTime.now());
  }

  bool needsDay(DateTime date, {DateTime? through}) {
    final day = DateUtils.dateOnly(date);
    final today = DateUtils.dateOnly(DateTime.now());
    final earliest = DateTime(today.year, today.month, today.day - 7);
    final snapshot = recordFor(day);
    final stale = through != null && !through.isAfter(DateTime.now()) && snapshot?.readAt.isBefore(through) == true;
    return connected &&
        !day.isBefore(earliest) &&
        !day.isAfter(today) &&
        (snapshot == null || stale) &&
        errorFor(day) == null &&
        !loadingFor(day);
  }

  void ensureDay(DateTime date, {DateTime? through}) {
    if (needsDay(date, through: through)) unawaited(refreshDay(date));
  }

  Future<void> refresh() => refreshDay(_day);

  Future<void> refreshDay(DateTime date) {
    final day = DateUtils.dateOnly(date);
    final id = _device;
    if (!Es100HealthMetric.anyEnabled ||
        _disposed ||
        id == null ||
        !connected ||
        _owner != SharedPreferencesUtil().uid) {
      return Future.value();
    }
    if (_pending[day] case final pending?) return pending;
    final revision = _requestRevision;
    bool current() => !_disposed && revision == _requestRevision && _owner == SharedPreferencesUtil().uid && connected;
    _errors.remove(day);
    final request = _queue.then((_) async {
      if (!current()) return;
      try {
        final owned = await ownsEs100(id, _owner);
        if (!current()) return;
        if (!owned) throw PlatformException(code: 'es100_pairing_required');
        final readAt = DateTime.now();
        final previous = recordFor(day);
        final snapshot = await readEs100Health(
          id,
          day: day,
          isCurrent: current,
          onProgress: (snapshot) {
            if (!current() || snapshot.readings.isEmpty) return;
            _snapshots[day] = (
              data: snapshot.withPrevious(previous?.data, partial: true),
              readAt: previous?.readAt ?? readAt,
            );
            _notify();
          },
          beforeRead: () async {
            if (!current()) throw const FormatException('ES100 health request ended');
            final status =
                await es100Channel.invokeMethod<int>('status', {'id': id}).timeout(const Duration(seconds: 5));
            // UTERecordMgr.h defines 1 as idle. Health reads share the SDK command queue.
            if (status != 1) throw PlatformException(code: 'es100_busy');
          },
        );
        if (current()) {
          _snapshots[day] = (data: snapshot.withPrevious(previous?.data, partial: false), readAt: readAt);
          Logger.info('ES100 health ${day.toIso8601String()}: '
              'heart samples=${snapshot.samplesFor(Es100HealthMetric.heart).length}');
          if (snapshot.errors.isNotEmpty) {
            final failures =
                snapshot.errors.entries.map((entry) => '${entry.key.name}:${_healthErrorCode(entry.value)}').join(',');
            Logger.warning('ES100 health ${day.toIso8601String()} failed metrics=$failures');
          }
        }
      } on Exception catch (error) {
        if (current()) {
          if (error is PlatformException && error.code == 'es100_busy' && _busyRetried.add(day)) {
            Logger.info('ES100 health ${day.toIso8601String()}: band busy, scheduling retry');
            _busyRetryTimer?.cancel();
            _busyRetryTimer = Timer(const Duration(milliseconds: 1600), () {
              if (!_disposed && connected && _pending[day] == null) {
                unawaited(refreshDay(day));
              }
            });
          } else {
            _errors[day] = error;
            Logger.info(
                'ES100 health ${day.toIso8601String()}: ${error is PlatformException ? error.code : error.runtimeType}');
          }
        }
      }
    }).whenComplete(() {
      if (revision != _requestRevision) return;
      _pending.remove(day);
      _notify();
    });
    _pending[day] = request;
    _queue = request;
    _notify();
    return request;
  }

  String _healthErrorCode(Exception error) =>
      error is PlatformException ? '${error.code}:${error.details ?? ''}' : error.runtimeType.toString();

  Future<void> chooseDate(BuildContext context) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final earliest = DateTime(today.year, today.month, today.day - 7);
    final date = await showHmDatePickerSheet(
      context,
      // The band keeps about a week of history.
      minimumDate: earliest,
      maximumDate: today,
      initialDate: _day.isBefore(earliest) || _day.isAfter(today) ? today : _day,
    );
    if (date != null) selectDay(date);
  }

  void selectDay(DateTime date, {bool refresh = true}) {
    date = DateUtils.dateOnly(date);
    if (_disposed || _day == date) return;
    _day = date;
    _notify();
    if (refresh) refreshIfNeeded();
  }

  @override
  void dispose() {
    _disposed = true;
    _busyRetryTimer?.cancel();
    unawaited(_recordingEvents.cancel());
    pairedEs100.removeListener(_deviceChanged);
    es100LinkState.removeListener(_linkChanged);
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
  const Es100HealthPage({super.key, required this.active, this.controller, this.onOpenSettings});

  final bool active;
  final Es100HealthController? controller;
  final VoidCallback? onOpenSettings;

  @override
  State<Es100HealthPage> createState() => _Es100HealthPageState();
}

class _Es100HealthPageState extends State<Es100HealthPage> {
  late final _health = widget.controller ?? Es100HealthController();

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
    if (widget.controller == null) _health.dispose();
    super.dispose();
  }

  Future<void> _editGoals() => editEs100ActivityGoals(context, _health);

  void _openMetric(HmHealthPage page) => routeToPage(
        context,
        Es100HealthDetailPage(controller: _health, page: page),
      );

  void _askAboutHealth(Es100HealthSnapshot snapshot) {
    final day = _health.day;
    final next = DateTime(day.year, day.month, day.day + 1);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final l10n = context.l10n;
    final readings = {
      Es100HealthMetric.steps: chinese ? '步数' : 'Steps',
      Es100HealthMetric.calories: l10n.es100TodayCalories,
      Es100HealthMetric.sleep: chinese ? '睡眠分钟数' : 'Sleep minutes',
      Es100HealthMetric.heart: chinese ? '心率 BPM' : 'Heart rate BPM',
      Es100HealthMetric.stress: l10n.es100Stress,
      Es100HealthMetric.hrv: 'HRV',
      Es100HealthMetric.oxygen: l10n.es100BloodOxygen,
      Es100HealthMetric.bloodPressure: chinese ? '血压' : 'Blood pressure',
    };
    final mood = snapshot.samplesFor(Es100HealthMetric.mood).lastOrNull;
    final sleepEfficiency = hmSleepEfficiency(snapshot.sleep);
    final activityMinutes = hmEstimatedActiveMinutes(snapshot);
    final readiness = hmDailyReadinessScore(snapshot);
    final data = [
      if (readiness != null) '${chinese ? '今日状态评分' : 'Daily readiness score'} $readiness',
      for (final entry in readings.entries)
        if (snapshot.readings[entry.key] case final reading? when entry.key.enabled) '${entry.value} ${reading.value}',
      if (mood != null) '${chinese ? '设备记录的情绪' : 'Device-reported mood'} ${es100MoodLabel(context, mood.value)}',
      if (sleepEfficiency != null) '${chinese ? '睡眠效率' : 'Sleep efficiency'} $sleepEfficiency%',
      if (activityMinutes != null) chinese ? '估算活动分钟 $activityMinutes' : 'Estimated active minutes $activityMinutes',
    ];
    final prompt = chinese ? '请总结这一天的 ES100 健康数据' : 'Summarize this day’s ES100 readings';
    openChatSheet(
        context,
        ChatPage(
          initialChatContext: ChatPageContext(
            type: 'recap',
            mode: ChatRequestMode.health,
            title: l10n.categoryHealth,
            startDate: day.toUtc().toIso8601String(),
            endDate: next.subtract(const Duration(microseconds: 1)).toUtc().toIso8601String(),
          ),
          initialDraft: '$prompt\n${data.join(' · ')}',
        ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = MaterialLocalizations.of(context);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final formatter = OmiDateFormat.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final toolbarHeight = textScale > 1.2 ? kToolbarHeight * textScale.clamp(1.0, 1.45) : kToolbarHeight;

    return HmBackground(
      washHeight: 340,
      child: ListenableBuilder(
        listenable: Listenable.merge([_health, es100LinkState]),
        builder: (context, _) {
          final record = _health.record;
          final hasDevice = _health.device != null;
          final readings = record?.data.readings;
          final sleep = int.tryParse(readings?[Es100HealthMetric.sleep]?.value ?? '');
          final steps = int.tryParse(readings?[Es100HealthMetric.steps]?.value ?? '');
          final heart = readings?[Es100HealthMetric.heart]?.value;
          final stress = int.tryParse(readings?[Es100HealthMetric.stress]?.value ?? '');
          final activity = record == null ? null : hmEstimatedActiveMinutes(record.data);
          final heartSamples = record?.data.samplesFor(Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
          final summary = [
            if (sleep != null) '${l10n.es100Sleep} ${OmiDuration.compact(sleep * 60, l10n)}',
            if (steps != null) chinese ? '${locale.formatDecimal(steps)} 步' : '${locale.formatDecimal(steps)} steps',
            if (heart != null) '${l10n.es100LatestHeartRate} $heart',
          ];
          final dateLabel = formatter.weekdayDate(_health.day);
          final updatedAt = record?.readAt;
          final timestamp = updatedAt == null ? null : formatter.time(updatedAt);
          final canSync = _health.connected && !_health.loading;
          final syncInk = canSync ? HmColors.text : HmColors.textTertiary;

          return Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: HmColors.text,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              centerTitle: false,
              titleSpacing: 4,
              toolbarHeight: toolbarHeight,
              automaticallyImplyLeading: false,
              leadingWidth: 56,
              leading: Center(
                child: OmiBackButton.circled(
                  color: HmColors.text,
                  fillColor: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                  border: Border.all(
                    color: HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder,
                    width: 1,
                  ),
                  boxShadow: HmColors.cardShadowForTheme,
                ),
              ),
              title: _HealthAppBarTitle(
                title: chinese ? '健康数据' : 'Health data',
                subtitle: timestamp == null ? dateLabel : '$dateLabel · $timestamp',
              ),
              actions: [
                Center(
                  widthFactor: 1,
                  child: HmGlassPill(
                    key: const Key('health_refresh'),
                    semanticLabel: l10n.sync,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    onTap: canSync ? _health.refresh : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        OmiActivityRing(
                          active: _health.loading,
                          color: syncInk,
                          diameter: 16,
                          child: Icon(Icons.refresh_rounded, size: 14, color: syncInk),
                        ),
                        Text(l10n.sync, maxLines: 1, style: TextStyle(color: syncInk)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                HmGlassIconButton(
                  key: const Key('health_choose_date'),
                  label: l10n.date,
                  color: HmColors.text,
                  icon: const Icon(Icons.calendar_today_outlined, size: 17),
                  onPressed: () => _health.chooseDate(context),
                ),
                if (widget.onOpenSettings != null)
                  HmGlassIconButton(
                    icon: Icon(Icons.settings_outlined, size: 18, color: HmColors.text),
                    label: l10n.settings,
                    onPressed: widget.onOpenSettings,
                  ),
                const SizedBox(width: 8),
              ],
            ),
            body: SafeArea(
              top: false,
              bottom: false,
              child: RefreshIndicator(
                color: HmColors.primary,
                onRefresh: _health.refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: OmiSpacing.xxl),
                  children: [
                    _HealthHero(
                      controller: _health,
                      snapshot: record?.data,
                      activityMinutes: activity,
                      stress: stress,
                      summary: summary,
                      onOpen: _openMetric,
                      onAsk: record == null || record.data.readings.isEmpty ? null : () => _askAboutHealth(record.data),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (Es100HealthMetric.anyEnabled && (!hasDevice || (!_health.connected && record == null)))
                            HmConnectCard(
                              title: hasDevice ? context.l10n.deviceDisconnectedTitle('ES100') : l10n.connectDevice,
                              subtitle: chinese
                                  ? '连接 ES100 手环后查看活动、睡眠和心率'
                                  : 'Connect your ES100 band to view activity, sleep, and heart rate.',
                              onTap: () => routeToPage(
                                context,
                                _health.device != null
                                    ? Es100DevicePage(deviceId: _health.device!)
                                    : const ConnectedDevice(),
                              ),
                            ),
                          if (!_health.loading && (_health.error != null || (record?.data.errors.isNotEmpty ?? false)))
                            HmCard(
                              child: OmiErrorState(
                                message: chinese ? '手环健康数据同步失败' : 'Could not sync health data from the band',
                                onRetry: _health.connected ? _health.refresh : null,
                              ),
                            ),
                          if (heartSamples.isNotEmpty)
                            _HealthRecordingMatches(
                              key: ValueKey((SharedPreferencesUtil().uid, _health.day)),
                              controller: _health,
                              day: _health.day,
                              heart: heartSamples,
                              readAt: record!.readAt,
                            ),
                          Es100HealthDashboard(
                            snapshot: record?.data,
                            day: _health.day,
                            controller: _health,
                            goals: _health.goals,
                            onOpen: _openMetric,
                          ),
                          const SizedBox(height: OmiSpacing.xs),
                          HmGroup(children: [
                            if (HmHealthPage.activity.enabled)
                              HmRow(
                                title: chinese ? '编辑活动目标' : 'Edit activity goals',
                                icon: Icons.flag_outlined,
                                onTap: _editGoals,
                              ),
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
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HealthRecordingMatches extends StatefulWidget {
  const _HealthRecordingMatches({
    super.key,
    required this.controller,
    required this.day,
    required this.heart,
    required this.readAt,
  });

  final Es100HealthController controller;
  final DateTime day;
  final List<Es100HealthSample> heart;
  final DateTime readAt;

  @override
  State<_HealthRecordingMatches> createState() => _HealthRecordingMatchesState();
}

class _HealthRecordingMatchesState extends State<_HealthRecordingMatches> {
  final _owner = SharedPreferencesUtil().uid;
  late final _api = ConversationApi(baseUrl: Env.apiBaseUrl ?? '');
  late var _request = _load();
  int _loadRevision = 0;

  @override
  void didUpdateWidget(covariant _HealthRecordingMatches oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.readAt != widget.readAt) _request = _load();
  }

  Future<({List<ServerConversation> items, bool ok, bool truncated})> _load() async {
    final (start, _) = dayDateBounds(widget.day);
    // Include the preceding night so a recording crossing midnight can match the new day's samples.
    final previous = DateTime(start.year, start.month, start.day - 1);
    // The list filters on creation time. Keep late uploads in scope, then match by recorded time.
    final end = DateTime.now();
    final revision = ++_loadRevision;
    final items = <String, ServerConversation>{};
    const limit = 50;
    var offset = 0;
    try {
      while (mounted && _owner == SharedPreferencesUtil().uid && revision == _loadRevision) {
        final result = await _api
            .list(startDate: previous, endDate: end, limit: limit, offset: offset)
            .timeout(const Duration(seconds: 15));
        if (result is ApiFailure<List<ServerConversation>>) {
          Logger.warning('ES100 recording matches: ${result.problem}');
          break;
        }
        final page = result as ApiSuccess<List<ServerConversation>>;
        final truncated = page.truncated || page.rejectedRows > 0;
        items.addEntries(page.data.map((item) => MapEntry(item.id, item)));
        if (truncated || page.data.length < limit) {
          return (items: items.values.toList(), ok: true, truncated: truncated);
        }
        offset += page.data.length;
      }
    } on Exception catch (error) {
      // Keep completed pages available if a later request times out.
      Logger.warning('ES100 recording matches: ${error.runtimeType}');
    }
    return (items: items.values.toList(), ok: items.isNotEmpty, truncated: items.isNotEmpty);
  }

  void _retry() => setState(() => _request = _load());

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _request,
        builder: (context, result) {
          if (_owner != SharedPreferencesUtil().uid) return const SizedBox.shrink();
          final chinese = Localizations.localeOf(context).languageCode == 'zh';
          final data = result.data;
          if (result.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(OmiSpacing.sm),
              child: Center(child: OmiSpinner(size: OmiSpinnerSize.small)),
            );
          }
          if (data == null || !data.ok) {
            return HmCard(
              child: OmiErrorState(
                message: chinese ? '无法加载心率关联的录音' : 'Could not load recordings for heart rate matching',
                onRetry: _retry,
              ),
            );
          }
          final peakByRecording = <String, Es100HealthSample>{};
          final candidates = <ServerConversation>[];
          for (final conversation in data.items) {
            if (conversation.isLocked || conversation.isHiddenFromDefaultList) continue;
            final window = Es100HealthController.recordingWindow(conversation);
            if (window == null || window.start == window.end) continue;
            final start = window.start.millisecondsSinceEpoch / 1000;
            final end = window.end.millisecondsSinceEpoch / 1000;
            Es100HealthSample? peak;
            for (final sample in widget.heart) {
              if (sample.timestamp < start) continue;
              if (sample.timestamp > end) break;
              if (peak == null || sample.value > peak.value) peak = sample;
            }
            if (peak == null) continue;
            candidates.add(conversation);
            peakByRecording[conversation.id] = peak;
          }
          final matches = CaptureGroupPresentation.collapse(candidates)
            ..sort((a, b) => peakByRecording[b.id]!.timestamp.compareTo(peakByRecording[a.id]!.timestamp));
          if (matches.isEmpty && !data.truncated) return const SizedBox.shrink();
          final dates = OmiDateFormat.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.xxs, OmiSpacing.sm, OmiSpacing.xxs, OmiSpacing.sm),
                child: Row(
                  spacing: OmiSpacing.xs,
                  children: [
                    ExcludeSemantics(child: Icon(Icons.mic_rounded, size: 14, color: HmColors.recordingLink)),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          chinese ? '对话时的心率变化' : 'Heart rate during conversations',
                          style: HmType.unit.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (matches.isNotEmpty)
                HmGroup(children: [
                  for (final conversation in matches)
                    _recordingRow(context, conversation, peakByRecording[conversation.id]!, dates),
                ]),
              if (data.truncated)
                HmRow(
                  title: chinese ? '部分录音暂未读取' : 'Some recordings could not be loaded',
                  icon: Icons.refresh_rounded,
                  onTap: _retry,
                ),
              const SizedBox(height: OmiSpacing.sm),
            ],
          );
        },
      );

  Widget _recordingRow(
    BuildContext context,
    ServerConversation conversation,
    Es100HealthSample peak,
    OmiDateFormat dates,
  ) {
    final time = DateTime.fromMillisecondsSinceEpoch(peak.timestamp * 1000);
    final origin = conversation.startedAt;
    final offset = origin == null ? null : time.difference(origin).inMilliseconds / 1000;
    final l10n = context.l10n;
    final title = presentableConversationTitle(conversation);
    final stress = widget.controller.samplesDuring(conversation, Es100HealthMetric.stress).lastOrNull;
    final stressFraction = stress == null ? null : (stress.value / 100).clamp(0.0, 1.0);
    final mood = widget.controller.samplesDuring(conversation, Es100HealthMetric.mood).lastOrNull;
    final contextLabel = [
      if (mood != null) es100MoodLabel(context, mood.value),
      if (stress != null) '${l10n.es100Stress} ${stress.value}',
    ].join(' · ');
    return InkWell(
      key: ValueKey(conversation.id),
      onTap: () {
        if (_owner != SharedPreferencesUtil().uid) return;
        routeToPage(
          context,
          ConversationDetailPage(
            conversation: conversation,
            health: widget.controller,
            initialSeekStart: conversation.hasAudio() && offset != null && offset >= 0 ? offset : null,
          ),
        );
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.sm),
          child: Row(
            spacing: OmiSpacing.xs,
            children: [
              Flexible(
                child: Text(dates.time(time), style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits)),
              ),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title.isEmpty ? recordingFallbackTitle(conversation, l10n, dates: dates) : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HmType.secondary.copyWith(color: HmColors.text, fontWeight: FontWeight.w600),
                    ),
                    if (contextLabel.isNotEmpty) ...[
                      const SizedBox(height: OmiSpacing.xxs),
                      Wrap(
                        spacing: OmiSpacing.xs,
                        runSpacing: OmiSpacing.xxs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(contextLabel, style: HmType.caption),
                          if (stressFraction != null)
                            ExcludeSemantics(
                              child: SizedBox(
                                width: 56,
                                child: LinearProgressIndicator(
                                  value: stressFraction,
                                  minHeight: OmiSpacing.xxs,
                                  borderRadius: OmiRadius.pillAll,
                                  backgroundColor: HmColors.track,
                                  color: Color.lerp(HmColors.mint, HmColors.recordingHeartTrace, stressFraction),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              ExcludeSemantics(child: Icon(Icons.favorite_rounded, color: HmColors.recordingPeak, size: 13)),
              Text(
                '${peak.value}',
                semanticsLabel: '${peak.value} BPM',
                style: HmType.unit.copyWith(color: HmColors.recordingPeak, fontFeatures: HmType.recordingDigits),
              ),
              const ExcludeSemantics(
                child: Icon(Icons.chevron_right_rounded, size: 16, color: HmColors.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HealthAppBarTitle extends StatelessWidget {
  const _HealthAppBarTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: HmType.section.copyWith(fontSize: 20),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            subtitle,
            style: HmType.caption.copyWith(fontSize: 10.5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      );
}

class _HealthHero extends StatelessWidget {
  const _HealthHero({
    required this.controller,
    required this.snapshot,
    required this.activityMinutes,
    required this.stress,
    required this.summary,
    required this.onOpen,
    required this.onAsk,
  });

  final Es100HealthController controller;
  final Es100HealthSnapshot? snapshot;
  final int? activityMinutes;
  final int? stress;
  final List<String> summary;
  final ValueChanged<HmHealthPage> onOpen;
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final language = Localizations.localeOf(context);
    final chinese = language.languageCode == 'zh';
    final today = DateUtils.dateOnly(DateTime.now());
    final day = controller.day;
    final daysBack =
        DateTime.utc(today.year, today.month, today.day).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
    final start = (daysBack ~/ 3 * 3).clamp(0, 5).toInt();
    final quickDates = List.generate(3, (index) => DateTime(today.year, today.month, today.day - start - index));
    final formatter = OmiDateFormat.of(context);
    final weekday = DateFormat.E(formatter.localeName);
    final readiness = hmDailyReadinessScore(snapshot);
    final gauges = [
      _HealthGauge(
        label: chinese ? '今日状态' : 'Daily readiness',
        color: HmColors.mint,
        value: readiness,
        progress: readiness == null ? null : readiness / 100,
        onTap: () => showHmReadinessSheet(context, snapshot: snapshot, onOpen: onOpen),
      ),
      _HealthGauge(
        label: chinese ? '活动（估算）' : 'Activity (est.)',
        color: HmColors.scheduleSelected,
        value: activityMinutes,
        unit: chinese ? '/ ${controller.goals.minutes} 分钟' : '/ ${controller.goals.minutes} min',
        progress: activityMinutes == null ? null : activityMinutes! / controller.goals.minutes,
        onTap: () => onOpen(HmHealthPage.activity),
      ),
      _HealthGauge(
        label: l10n.es100Stress,
        color: HmColors.primaryFill,
        value: stress,
        progress: stress == null ? null : stress! / 100,
        onTap: () => onOpen(HmHealthPage.stress),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, OmiSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: const Key('health_quick_dates'),
            decoration: BoxDecoration(
              color: HmColors.isDark ? HmColors.card : HmColors.glass,
              borderRadius: OmiRadius.pillAll,
              border: Border.all(
                color: HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder,
                width: 1,
              ),
              boxShadow: HmColors.cardShadowForTheme,
            ),
            padding: const EdgeInsets.all(3),
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                children: [
                  for (final date in quickDates)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: date == day,
                        label: dates.formatFullDate(date),
                        excludeSemantics: true,
                        child: InkWell(
                          borderRadius: OmiRadius.pillAll,
                          onTap: () {
                            if (date != day) {
                              OmiHaptics.selection();
                              controller.selectDay(date);
                            }
                          },
                          child: AnimatedContainer(
                            duration: OmiMotion.of(context).standard,
                            curve: OmiMotion.standardCurve,
                            constraints: const BoxConstraints(minHeight: 38),
                            padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs, vertical: 6),
                            decoration: BoxDecoration(
                              color: date == day ? HmColors.segmentedThumb : Colors.transparent,
                              borderRadius: OmiRadius.pillAll,
                              boxShadow: date == day ? HmColors.cardShadowForTheme : null,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${weekday.format(date)} ${dates.formatDecimal(date.day)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: HmType.caption.copyWith(
                                color: date == day ? HmColors.text : HmColors.textSecondary,
                                fontWeight: date == day ? FontWeight.w600 : FontWeight.w500,
                                fontFeatures: HmType.recordingDigits,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: OmiSpacing.sm),
          LayoutBuilder(builder: (context, constraints) {
            const gap = OmiSpacing.sm;
            final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
            return constraints.maxWidth < 280 || largeText
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: gap, children: gauges)
                : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: gap, children: [
                    for (final gauge in gauges) Expanded(child: gauge),
                  ]);
          }),
          if (onAsk != null) ...[
            const SizedBox(height: OmiSpacing.sm),
            HmCard(
              key: const Key('health_ask_summary'),
              onTap: onAsk,
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          chinese ? '今日小结' : 'Daily summary',
                          style: HmType.caption.copyWith(
                            color: HmColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(summary.isEmpty ? (chinese ? '问问 Hollamuse' : 'Ask Hollamuse') : summary.join(' · '),
                            style: HmType.secondary.copyWith(color: HmColors.text, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const SizedBox(width: OmiSpacing.xs),
                  Icon(Icons.north_east_rounded, size: 16, color: HmColors.textSecondary),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HealthGauge extends StatelessWidget {
  const _HealthGauge({required this.label, required this.color, this.value, this.unit, this.progress, this.onTap});

  final String label;
  final Color color;
  final int? value;
  final String? unit;
  final double? progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reading = value;
    return HmCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(4, OmiSpacing.xs, 4, OmiSpacing.sm),
      onTap: onTap,
      child: Column(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size.square(70),
                painter: HmOpenGaugePainter(progress: progress, color: color, trackColor: HmColors.track),
              ),
              Column(
                children: [
                  Text(reading == null ? '—' : MaterialLocalizations.of(context).formatDecimal(reading),
                      style: OmiType.title3.copyWith(color: HmColors.text, fontWeight: FontWeight.w700)),
                  if (reading != null && unit != null)
                    Text(unit!,
                        textAlign: TextAlign.center, style: OmiType.caption.copyWith(color: HmColors.textTertiary)),
                ],
              ),
            ],
          ),
          Text(label, textAlign: TextAlign.center, style: HmType.caption.copyWith(color: HmColors.textSecondary)),
        ],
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
            HmIconBadge(icon: Icons.watch_rounded, color: HmColors.primary, size: 44),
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

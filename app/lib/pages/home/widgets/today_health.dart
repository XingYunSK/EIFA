import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_charts.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/conversations/conversation_title.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

typedef TodayHealthEvent = ({
  DateTime? time,
  HmHealthPage page,
  int? minutes,
  int? steps,
  String? calories,
  int? sleepEfficiency,
  DateTime? activityReadAt,
  DateTime? stepGoalAt,
  DateTime? activeGoalAt,
});

typedef _RecordingMarker = ({ServerConversation recording, int timestamp, Es100HealthSample? heart});

const double _kClusterBadgeFontSize = 9.0;

List<TodayHealthEvent> todayHealthEvents(Es100HealthController health, DateTime day) {
  final record = health.recordFor(day);
  if (record == null) return const [];
  final data = record.data;
  final historicalDay = day.isBefore(DateUtils.dateOnly(record.readAt));
  final sleepEndSeconds = data.sleepEndedAt ?? (historicalDay && data.sleep.isNotEmpty ? hmSleepEnd(data.sleep) : null);
  final sleepEnd = sleepEndSeconds == null ? null : DateTime.fromMillisecondsSinceEpoch(sleepEndSeconds * 1000);
  final sleepMinutes = data.readings[Es100HealthMetric.sleep]?.value;
  final activeMinuteTimes = hmActiveMinuteTimes(data);
  final minutes = activeMinuteTimes?.length;
  final steps = int.tryParse(data.readings[Es100HealthMetric.steps]?.value ?? '');
  final calories = data.readings[Es100HealthMetric.calories]?.value;
  final sleepEfficiency = hmSleepEfficiency(data.sleep);
  DateTime? stepGoalAt;
  var stepTotal = 0;
  if (steps != null && steps >= health.goals.steps && health.goals.steps > 0) {
    for (final sample in data.samplesFor(Es100HealthMetric.steps)) {
      stepTotal += sample.value;
      if (stepTotal >= health.goals.steps) {
        stepGoalAt = DateTime.fromMillisecondsSinceEpoch(sample.timestamp * 1000);
        break;
      }
    }
  }
  final minuteGoal = health.goals.minutes;
  final activeGoalAt = activeMinuteTimes != null && minuteGoal > 0 && activeMinuteTimes.length >= minuteGoal
      ? DateTime.fromMillisecondsSinceEpoch(activeMinuteTimes[minuteGoal - 1] * 1000)
      : null;
  final latestMilestone =
      activeGoalAt != null && (stepGoalAt == null || activeGoalAt.isAfter(stepGoalAt)) ? activeGoalAt : stepGoalAt;
  return [
    if (sleepEnd != null && !sleepEnd.isAfter(record.readAt) && DateUtils.isSameDay(sleepEnd, day))
      (
        time: sleepEnd,
        page: HmHealthPage.sleep,
        minutes: int.tryParse(sleepMinutes ?? ''),
        steps: null,
        calories: null,
        sleepEfficiency: sleepEfficiency,
        activityReadAt: null,
        stepGoalAt: null,
        activeGoalAt: null,
      ),
    if ((minutes ?? 0) > 0 || (steps ?? 0) > 0 || (data.activeCaloriesMilliKcal ?? 0) > 0)
      (
        // A historical day's read can happen later. Keep that date in the
        // card's "as of" label without placing it on the day's time rail.
        time: latestMilestone ?? (DateUtils.isSameDay(day, record.readAt) ? record.readAt : null),
        page: HmHealthPage.activity,
        minutes: minutes,
        steps: steps,
        calories: calories,
        sleepEfficiency: null,
        activityReadAt: record.readAt,
        stepGoalAt: stepGoalAt,
        activeGoalAt: activeGoalAt,
      ),
  ]..sort((a, b) {
      final left = a.time;
      final right = b.time;
      if (left == null) return right == null ? 0 : 1;
      if (right == null) return -1;
      return right.compareTo(left);
    });
}

class TodayTimelineRow extends StatelessWidget {
  const TodayTimelineRow({super.key, required this.time, required this.child});

  final DateTime? time;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return Padding(padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md), child: child);
    }
    const railWidth = 48.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
      child: Stack(
        children: [
          if (time != null)
            PositionedDirectional(
              start: railWidth / 2,
              top: 36,
              bottom: 0,
              child: VerticalDivider(width: 1, thickness: 1, color: HmColors.divider),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: railWidth,
                child: Padding(
                  padding: const EdgeInsets.only(top: OmiSpacing.md),
                  child: time == null
                      ? null
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(OmiDateFormat.of(context).time(time!.toLocal()), style: HmType.caption),
                        ),
                ),
              ),
              const SizedBox(width: OmiSpacing.sm),
              Expanded(child: child),
            ],
          ),
        ],
      ),
    );
  }
}

class TodayHealthOverview extends StatefulWidget {
  const TodayHealthOverview({
    super.key,
    required this.health,
    required this.day,
    this.conversations = const [],
    this.onOpenSettings,
    this.focusedRecordingId,
    this.onFocusRecording,
  });

  final Es100HealthController health;
  final DateTime day;
  final List<ServerConversation> conversations;
  final VoidCallback? onOpenSettings;
  final String? focusedRecordingId;
  final ValueChanged<String?>? onFocusRecording;

  @override
  State<TodayHealthOverview> createState() => _TodayHealthOverviewState();
}

class _TodayHealthOverviewState extends State<TodayHealthOverview> {
  bool _chartExpanded = false;
  final Map<String, GlobalKey> _chipKeys = {};

  @override
  void didUpdateWidget(covariant TodayHealthOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final focusedId = widget.focusedRecordingId;
    if (focusedId != null && focusedId != oldWidget.focusedRecordingId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final chipContext = _chipKeys[focusedId]?.currentContext;
        if (chipContext != null) {
          Scrollable.ensureVisible(
            chipContext,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: 0.5,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final health = widget.health;
    final day = widget.day;
    final focusedRecordingId = widget.focusedRecordingId;
    final onFocusRecording = widget.onFocusRecording;
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final record = health.recordFor(day);
    final data = record?.data;
    final heart = data?.samplesFor(Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
    final stress = data?.readings[Es100HealthMetric.stress]?.value;
    final sleep = int.tryParse(data?.readings[Es100HealthMetric.sleep]?.value ?? '');
    final window = hmDayWindow(day);
    final dates = OmiDateFormat.of(context);
    final recordings = widget.conversations
        .where((item) =>
            DateUtils.isSameDay(item.occurredAt.toLocal(), day) && !item.isHiddenFromDefaultList && !item.isLocked)
        .toList()
      ..sort((left, right) => left.occurredAt.compareTo(right.occurredAt));

    // End the current day's chart at the most recent observed time. For a
    // past day, keep the full day visible even when it was read later.
    final readAt = record?.readAt;
    final chartEnd = DateUtils.isSameDay(day, DateTime.now())
        ? [
            window.start + 1,
            if (readAt != null && DateUtils.isSameDay(day, readAt)) hmSeconds(readAt),
            if (heart.isNotEmpty) heart.last.timestamp,
            if (recordings.isNotEmpty) hmSeconds(recordings.last.occurredAt),
          ].reduce((latest, time) => latest > time ? latest : time).clamp(window.start + 1, window.end - 1).toInt()
        : window.end - 1;
    String tick(int seconds) => dates.time(DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
    final markers = <_RecordingMarker>[
      for (final recording in recordings) _recordingMarker(recording, heart),
    ]..sort((left, right) => left.timestamp.compareTo(right.timestamp));
    final peak = heart.isEmpty ? null : heart.reduce((left, right) => left.value >= right.value ? left : right);
    final focusedMarker =
        focusedRecordingId == null ? null : markers.where((m) => m.recording.id == focusedRecordingId).firstOrNull;
    String topic(ServerConversation conversation) {
      final title = presentableConversationTitle(conversation);
      return title.isNotEmpty ? title : transcriptFallbackTitle(conversation) ?? l10n.recordings;
    }

    final heartReading = heart.isEmpty ? null : heart.last.value;
    final recordingSeconds = recordings.fold<int>(
      0,
      (total, recording) {
        final seconds = recording.getDurationInSeconds();
        return total + (seconds > 0 ? seconds : 0);
      },
    );
    final timeAxis = HmCompressedTimeAxis.fromTimestamps(
      start: window.start,
      end: chartEnd,
      timestamps: [
        for (final sample in heart) sample.timestamp,
        for (final marker in markers) marker.timestamp,
      ],
    );
    final highlightBands = <HmHighlightBand>[
      for (final recording in recordings)
        () {
          final recWindow = Es100HealthController.recordingWindow(recording);
          final bandStart = recWindow != null ? hmSeconds(recWindow.start) : hmSeconds(recording.occurredAt);
          final rawEnd = recWindow != null ? hmSeconds(recWindow.end) : bandStart;
          final bandEnd = rawEnd > bandStart ? rawEnd : bandStart + math.max<int>(0, recording.getDurationInSeconds());
          return (start: bandStart, end: bandEnd, focused: recording.id == focusedRecordingId);
        }(),
    ];
    final chart = HmTrendPainter(
      samples: heart,
      color: HmColors.primaryFill,
      start: window.start,
      end: chartEnd,
      timeAxis: timeAxis,
      showMidline: true,
      highlightBands: highlightBands,
      lineGradient: const LinearGradient(
        colors: [
          HmColors.mint,
          HmColors.primaryFill,
          HmColors.recordingHeartTrace,
          HmColors.mint,
          HmColors.primaryFill
        ],
        stops: [0, .32, .54, .78, 1],
      ),
    );

    Future<void> openRecordings(List<_RecordingMarker> items) async {
      final selected = items.length == 1
          ? items.single
          : await showOmiSheet<_RecordingMarker>(
              context: context,
              title: l10n.recordings,
              builder: (sheetContext) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final item in items)
                      ListTile(
                        title: Text(topic(item.recording)),
                        subtitle: Text(tick(item.timestamp)),
                        onTap: () => Navigator.of(sheetContext).pop(item),
                      ),
                  ],
                ),
              ),
            );
      if (!context.mounted || selected == null) return;
      if (onFocusRecording != null && selected.recording.id != focusedRecordingId) {
        OmiHaptics.selection();
        onFocusRecording(selected.recording.id);
        return;
      }
      await routeToPage(
        context,
        ConversationDetailPage(
          conversation: selected.recording,
          health: health,
          playRecordingStartMarker: true,
          recordingMarkerAt:
              selected.heart == null ? null : DateTime.fromMillisecondsSinceEpoch(selected.timestamp * 1000),
        ),
      );
    }

    final steps = int.tryParse(data?.readings[Es100HealthMetric.steps]?.value ?? '');
    final today = DateUtils.isSameDay(day, DateTime.now());
    final title = today ? (chinese ? '今日健康' : 'Today’s health') : l10n.categoryHealth;
    final primaryMetric = heartReading != null
        ? (label: '$title · ${chinese ? '心率' : 'Heart rate'}', value: '$heartReading', unit: 'BPM')
        : (stress != null && stress.isNotEmpty)
            ? (label: '$title · ${l10n.es100Stress}', value: stress, unit: '')
            : sleep != null
                ? (label: '$title · ${l10n.es100Sleep}', value: OmiDuration.compact(sleep * 60, l10n), unit: '')
                : null;
    final subMetrics = <({String label, String value, String unit})>[
      if (heartReading != null && stress != null && stress.isNotEmpty)
        (label: l10n.es100Stress, value: stress, unit: ''),
      if (steps != null)
        (label: chinese ? '步数' : 'Steps', value: MaterialLocalizations.of(context).formatDecimal(steps), unit: ''),
      (
        label: chinese ? '今日录音' : 'Recorded',
        value: recordingSeconds > 0 ? '${(recordingSeconds / 60).ceil()}' : '0',
        unit: 'min',
      ),
      if (sleep != null && heartReading != null)
        (label: l10n.es100Sleep, value: OmiDuration.compact(sleep * 60, l10n), unit: ''),
    ].take(3).toList();
    final canExpand = heart.isNotEmpty || recordings.isNotEmpty;
    final showTrend = _chartExpanded && canExpand;
    void openAllHealth() {
      health.selectDay(day);
      routeToPage(
        context,
        Es100HealthPage(
          active: true,
          controller: health,
          onOpenSettings: widget.onOpenSettings,
        ),
      );
    }

    void openMetric(HmHealthPage page) {
      health.selectDay(day);
      routeToPage(context, Es100HealthDetailPage(controller: health, page: page));
    }

    String stamp(DateTime time) => DateUtils.isSameDay(time, DateTime.now())
        ? dates.time(time)
        : '${dates.monthDay(time)} ${dates.time(time)}';
    final footer = readAt != null && (data?.readings.isNotEmpty ?? false)
        ? (chinese ? '${stamp(readAt.toLocal())} 更新' : 'Updated ${stamp(readAt.toLocal())}')
        : '';

    if (!health.connected && data == null && !health.loadingFor(day) && recordingSeconds == 0) {
      final unpaired = health.device == null;
      return HmCard(
        key: const ValueKey('today_health_disconnected_banner'),
        color: HmColors.isDark ? null : HmColors.glass,
        corners: HmCard.radiusHero,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        margin: const EdgeInsets.only(bottom: 10),
        onTap: widget.onOpenSettings ?? openAllHealth,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unpaired
                        ? (chinese ? '连接 Hollamuse 手环' : 'Connect Hollamuse Band')
                        : (chinese ? '手环未连接' : 'Band disconnected'),
                    style: OmiType.callout.copyWith(fontWeight: FontWeight.w600, color: OmiColors.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    unpaired
                        ? (chinese ? '配对后同步心率、睡眠与全天候录音' : 'Pair to sync heart rate, sleep, and recordings')
                        : (chinese ? '打开手环蓝牙或点击查看设备连接状态' : 'Turn on Bluetooth or tap to reconnect'),
                    style: HmType.caption.copyWith(color: HmColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            const ExcludeSemantics(child: HmAuraOrb(size: 46)),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 18, color: HmColors.textSecondary),
          ],
        ),
      );
    }

    final hasSyncError = health.errorFor(day) != null || (data?.errors.isNotEmpty ?? false);
    if (primaryMetric == null && !health.loadingFor(day) && !hasSyncError) {
      final recordedMinutes = recordingSeconds > 0 ? (recordingSeconds / 60).ceil() : 0;
      final headline = today
          ? (recordedMinutes > 0
              ? (chinese ? '今日已录音 $recordedMinutes 分钟' : 'Recorded $recordedMinutes min today')
              : (chinese ? '记得佩戴手环，别遗漏今天的重要细节' : 'Wear your band so you don’t miss today’s moments'))
          : (chinese ? '当天暂无佩戴记录' : 'No band data for this day');
      final subtitle = today
          ? (recordedMinutes > 0
              ? (chinese
                  ? '暂无心率与睡眠数据，佩戴手环可同步更多健康状态'
                  : 'No heart or sleep data yet. Wear your band to sync more health signals.')
              : (chinese
                  ? '全天佩戴可自动同步心率、睡眠与灵感录音'
                  : 'All-day wear automatically syncs heart rate, sleep, and recordings.'))
          : (chinese
              ? '佩戴手环可自动记录全天心率与睡眠变化'
              : 'Wear your band to automatically track heart rate and sleep.');
      return HmCard(
        key: const ValueKey('today_health_empty_prompt'),
        color: HmColors.isDark ? null : HmColors.glass,
        corners: HmCard.radiusHero,
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
        margin: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        today
                            ? (chinese ? '今日状态 · 待点亮' : 'Today · Waiting')
                            : '$title · ${dates.monthDay(day)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: HmColors.recordingLink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        headline,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          height: 1.32,
                          color: HmColors.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: HmColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const ExcludeSemantics(child: HmAuraOrb(size: 54)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (health.connected)
                  HmGlassPill(
                    key: const ValueKey('today_health_empty_refresh'),
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    onTap: () => health.refreshDay(day),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.refresh_rounded, size: 13.5, color: HmColors.text),
                        const SizedBox(width: 4),
                        Text(
                          chinese ? '刷新同步' : 'Refresh',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: HmColors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Spacer(),
                GestureDetector(
                  key: const ValueKey('today_health_details'),
                  behavior: HitTestBehavior.opaque,
                  onTap: openAllHealth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          chinese ? '健康详情' : 'Health details',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: HmColors.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.chevron_right_rounded, size: 16, color: HmColors.textSecondary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return HmCard(
      color: HmColors.isDark ? null : HmColors.glass,
      corners: HmCard.radiusHero,
      padding: EdgeInsets.fromLTRB(16, 16, 16, showTrend ? 16 : 10),
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('today_health_hero_explain'),
            borderRadius: HmCard.radiusMd,
            onTap: data == null
                ? null
                : () => showHmReadinessSheet(
                      context,
                      snapshot: data,
                      latestHeart: heartReading,
                      showHeartExplain: true,
                      onOpen: openMetric,
                      onOpenAllHealth: openAllHealth,
                    ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: primaryMetric == null
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: TextStyle(
                                    fontSize: 11.5, fontWeight: FontWeight.w500, color: HmColors.textSecondary)),
                            const SizedBox(height: 6),
                            const Text('—',
                                style: TextStyle(
                                    fontSize: 36, fontWeight: FontWeight.w300, height: 1.0, color: HmColors.textTertiary)),
                          ],
                        )
                      : _TodayHealthReading(
                          label: primaryMetric.label,
                          value: primaryMetric.value,
                          unit: primaryMetric.unit,
                          primary: true,
                        ),
                ),
                const SizedBox(width: 12),
                const ExcludeSemantics(child: HmAuraOrb(size: 62)),
              ],
            ),
          ),
          if (subMetrics.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, thickness: 0.5, color: HmColors.glassHairline),
            const SizedBox(height: 11),
            Row(
              children: [
                for (final metric in subMetrics)
                  Expanded(
                    child: _TodayHealthReading(
                      label: metric.label,
                      value: metric.value,
                      unit: metric.unit,
                      primary: false,
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  footer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5, color: HmColors.textTertiary, fontFeatures: HmType.recordingDigits),
                ),
              ),
              if (canExpand)
                OmiIconButton(
                  key: const ValueKey('today_health_trend'),
                  icon: Icon(showTrend ? Icons.expand_less_rounded : Icons.show_chart_rounded, size: 17),
                  color: showTrend ? HmColors.accent : HmColors.textSecondary,
                  label: showTrend ? (chinese ? '收起趋势' : 'Hide chart') : (chinese ? '查看趋势' : 'Show chart'),
                  onPressed: () => setState(() => _chartExpanded = !_chartExpanded),
                ),
              OmiIconButton(
                key: const ValueKey('today_health_details'),
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                color: HmColors.textSecondary,
                label: chinese ? '健康详情' : 'Health details',
                onPressed: openAllHealth,
              ),
            ],
          ),
          if (showTrend) ...[
            if (heart.isEmpty) Text(chinese ? '暂无心率采样' : 'No heart rate samples', style: HmType.caption),
            const SizedBox(height: OmiSpacing.sm),
            HmChart(
              height: 72,
              painter: chart,
              labels: const [],
              overlay: LayoutBuilder(builder: (context, constraints) {
                final size = constraints.biggest;
                if (size.width <= 0 || size.height <= 0 || focusedMarker == null) {
                  return const SizedBox.shrink();
                }
                final anchor = focusedMarker.heart != null
                    ? chart.pointFor(focusedMarker.heart!, size)
                    : Offset(chart.xForTimestamp(focusedMarker.timestamp, size), size.height / 2);
                final labelWidth = (size.width * .58).clamp(0.0, 190.0);
                return Stack(
                  children: [
                    Positioned(
                      left: anchor.dx.clamp(0.0, size.width - 1.5),
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          width: 1.5,
                          color: HmColors.recordingLink.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    if (focusedMarker.heart case final sample?)
                      Positioned(
                        left: (anchor.dx - 5).clamp(0.0, size.width - 10),
                        top: (anchor.dy - 5).clamp(0.0, size.height - 10),
                        child: IgnorePointer(
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: sample.value >= 100 || sample.timestamp == peak?.timestamp
                                  ? HmColors.recordingHeartTrace
                                  : HmColors.primaryFill,
                              border: Border.all(color: HmColors.card, width: 2),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: (anchor.dx - labelWidth / 2).clamp(0.0, size.width - labelWidth),
                      width: labelWidth,
                      top: 2,
                      child: IgnorePointer(
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs, vertical: OmiSpacing.xxs),
                          decoration: BoxDecoration(color: HmColors.primarySoft, borderRadius: OmiRadius.smAll),
                          child: Text(
                            '${tick(focusedMarker.timestamp)} · ${topic(focusedMarker.recording)}',
                            style: HmType.caption.copyWith(color: HmColors.recordingLink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ),
            if (markers.isNotEmpty)
              SizedBox(
                key: const ValueKey('today_health_recording_rail'),
                height: 26,
                child: LayoutBuilder(builder: (context, constraints) {
                  const target = 44.0;
                  final size = constraints.biggest;
                  if (size.width < target) return const SizedBox.shrink();
                  double markerX(_RecordingMarker item) => chart.xForTimestamp(item.timestamp, size);
                  double markerLeft(_RecordingMarker item) =>
                      (markerX(item) - target / 2).clamp(0.0, size.width - target);
                  final groups = <List<_RecordingMarker>>[];
                  for (final item in markers) {
                    if (groups.isEmpty || markerLeft(item) - markerLeft(groups.last.first) >= target) {
                      groups.add([item]);
                    } else {
                      groups.last.add(item);
                    }
                  }
                  double groupRight(int index) {
                    final right = markerLeft(groups[index].last) + target;
                    return index + 1 == groups.length ? right : right.clamp(0.0, markerLeft(groups[index + 1].first));
                  }

                  return Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 12.5,
                        child: Container(height: 1, color: HmColors.divider.withValues(alpha: 0.7)),
                      ),
                      for (final group in groups)
                        Builder(builder: (context) {
                          final centerX = group.length == 1
                              ? markerX(group.first)
                              : (markerX(group.first) + markerX(group.last)) / 2;
                          final groupFocused = group.any((m) => m.recording.id == focusedRecordingId);
                          final hasPeak = group.any((m) =>
                              m.heart != null && (m.heart!.value >= 100 || m.heart!.timestamp == peak?.timestamp));
                          final w = group.length > 1 ? 22.0 : (groupFocused ? 12.0 : 10.0);
                          final h = group.length > 1 ? 18.0 : w;
                          return Positioned(
                            left: (centerX - w / 2).clamp(0.0, size.width - w),
                            top: (size.height - h) / 2,
                            child: IgnorePointer(
                              child: Container(
                                width: w,
                                height: h,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: OmiRadius.pillAll,
                                  color: group.length > 1
                                      ? (groupFocused ? HmColors.primaryFill : HmColors.primarySoft)
                                      : groupFocused
                                          ? (hasPeak ? HmColors.recordingHeartTrace : HmColors.primaryFill)
                                          : (hasPeak
                                              ? HmColors.recordingHeartTrace
                                              : HmColors.primaryFill.withValues(alpha: 0.78)),
                                  border: Border.all(
                                    color: group.length > 1
                                        ? (groupFocused ? HmColors.primaryFill : HmColors.recordingLink)
                                        : HmColors.card,
                                    width: group.length > 1 ? 1 : 1.5,
                                  ),
                                ),
                                child: group.length == 1
                                    ? null
                                    : Text(
                                        group.length > 9 ? '9+' : '${group.length}',
                                        style: HmType.caption.copyWith(
                                          fontSize: _kClusterBadgeFontSize,
                                          color: groupFocused ? HmColors.primaryInk : HmColors.recordingLink,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                              ),
                            ),
                          );
                        }),
                      for (final (index, group) in groups.indexed)
                        Positioned(
                          left: markerLeft(group.first),
                          top: 0,
                          bottom: 0,
                          width: groupRight(index) - markerLeft(group.first),
                          child: Semantics(
                            button: true,
                            label: group.length == 1
                                ? '${tick(group.first.timestamp)} · ${topic(group.first.recording)}'
                                : (chinese ? '${group.length} 条录音' : '${group.length} recordings'),
                            child: InkWell(
                              onTap: () => openRecordings(group),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                    ],
                  );
                }),
              ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(tick(timeAxis.start), style: HmType.caption),
                Text(timeAxis.isInCollapsedGap(0.5) ? '···' : tick(timeAxis.timestampAt(0.5)), style: HmType.caption),
                Text(tick(timeAxis.end), style: HmType.caption),
              ],
            ),
            if (markers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: HmColors.primaryFill.withValues(alpha: 0.78),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      chinese ? '录音片段 · 点击圆点或胶囊查看对应对话' : 'Recordings · Tap a marker to inspect',
                      style: HmType.caption.copyWith(color: HmColors.textTertiary, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
          ],
          if (_chartExpanded && recordings.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(top: OmiSpacing.sm),
              child: Row(
                children: [
                  for (final item in markers)
                    Builder(builder: (context) {
                      final isFocused = item.recording.id == focusedRecordingId;
                      final isPeak = (item.heart?.value ?? 0) >= 100;
                      final focusedBg = isPeak ? HmColors.recordingHeartTrace : HmColors.primaryFill;
                      final focusedInk = isPeak ? HmColors.amberInk : HmColors.primaryInk;
                      return Padding(
                        key: _chipKeys.putIfAbsent(item.recording.id, GlobalKey.new),
                        padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                        child: ActionChip(
                          padding: EdgeInsets.zero,
                          labelPadding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs),
                          backgroundColor: isFocused ? focusedBg : HmColors.page,
                          shape: const RoundedRectangleBorder(borderRadius: OmiRadius.smAll),
                          side: BorderSide.none,
                          onPressed: () => openRecordings([item]),
                          label: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.textScalerOf(context).scale(
                                (MediaQuery.sizeOf(context).width * .36).clamp(146.0, 220.0),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  tick(item.timestamp),
                                  style: HmType.caption.copyWith(
                                    color: isFocused ? focusedInk : HmColors.textSecondary,
                                    fontFeatures: HmType.recordingDigits,
                                  ),
                                ),
                                const SizedBox(width: OmiSpacing.xxs),
                                Flexible(
                                  child: Text(
                                    topic(item.recording),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: HmType.caption.copyWith(
                                      color: isFocused ? focusedInk : HmColors.text,
                                      fontWeight: isFocused ? FontWeight.w600 : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (item.heart case final sample?) ...[
                                  const SizedBox(width: OmiSpacing.xxs),
                                  Text(
                                    '${sample.value}',
                                    style: HmType.caption.copyWith(
                                      color: isFocused
                                          ? focusedInk
                                          : (isPeak ? HmColors.recordingPeak : HmColors.methodologyInk),
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: HmType.recordingDigits,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          if (_chartExpanded && focusedMarker != null) ...[
            const SizedBox(height: OmiSpacing.sm),
            Divider(height: 1, thickness: .5, color: HmColors.divider),
            const SizedBox(height: OmiSpacing.xs),
            Row(
              children: [
                Icon(Icons.favorite_rounded, size: 14, color: HmColors.recordingPeak),
                const SizedBox(width: OmiSpacing.xs),
                Text(
                  [
                    tick(focusedMarker.timestamp),
                    if (focusedMarker.heart case final sample?) '${sample.value} BPM',
                  ].join(' · '),
                  style: HmType.caption.copyWith(
                    color: HmColors.text,
                    fontWeight: FontWeight.w600,
                    fontFeatures: HmType.recordingDigits,
                  ),
                ),
                const SizedBox(width: OmiSpacing.xs),
                Expanded(
                  child: Text(
                    topic(focusedMarker.recording),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HmType.caption.copyWith(color: HmColors.textSecondary),
                  ),
                ),
                const SizedBox(width: OmiSpacing.xs),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: HmColors.primarySoft,
                    foregroundColor: HmColors.recordingLink,
                    minimumSize: const Size(44, 34),
                    padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm),
                    shape: const StadiumBorder(),
                    textStyle: HmType.caption.copyWith(fontWeight: FontWeight.w600),
                  ),
                  onPressed: () => openRecordings([focusedMarker]),
                  child: Text(chinese ? '回听原声 ↗' : 'Listen ↗'),
                ),
              ],
            ),
          ],
          if (health.loadingFor(day))
            const Padding(
              padding: EdgeInsets.only(top: OmiSpacing.xs),
              child: Center(child: OmiSpinner(size: OmiSpinnerSize.small)),
            ),
          if (!health.loadingFor(day) && (health.errorFor(day) != null || (data?.errors.isNotEmpty ?? false)))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const Icon(Icons.sync_problem_rounded, size: 15, color: HmColors.textTertiary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      chinese ? '手环健康数据同步未完成' : 'Band health sync incomplete',
                      style: TextStyle(fontSize: 11.5, color: HmColors.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (health.connected)
                    HmGlassPill(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      onTap: () => health.refreshDay(day),
                      child: Text(l10n.tryAgain),
                    ),
                ],
              ),
            )
          else if (data != null &&
              !health.loadingFor(day) &&
              data.readings.keys.every((metric) => metric == Es100HealthMetric.calories) &&
              (data.activeCaloriesMilliKcal ?? 0) == 0)
            Text(chinese ? '当天暂无健康记录' : 'No health records for this day', style: HmType.secondary)
          else if (data == null && !health.loadingFor(day))
            Text(
              health.device == null ? l10n.connectDevice : (health.connected ? l10n.refresh : l10n.disconnected),
              style: HmType.secondary,
            ),
        ],
      ),
    );
  }
}

_RecordingMarker _recordingMarker(ServerConversation conversation, List<Es100HealthSample> dayHeart) {
  final window = Es100HealthController.recordingWindow(conversation);
  Es100HealthSample? peak;
  if (window != null && window.end.isAfter(window.start)) {
    final start = window.start.millisecondsSinceEpoch / 1000;
    final end = window.end.millisecondsSinceEpoch / 1000;
    for (final sample in dayHeart) {
      if (sample.timestamp < start) continue;
      if (sample.timestamp > end) break;
      if (peak == null || sample.value > peak.value) peak = sample;
    }
  }
  return (recording: conversation, timestamp: peak?.timestamp ?? hmSeconds(conversation.occurredAt), heart: peak);
}

class _TodayHealthReading extends StatelessWidget {
  const _TodayHealthReading({required this.label, required this.value, required this.unit, required this.primary});

  final String label;
  final String value;
  final String unit;
  final bool primary;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: primary ? 11.5 : 10.5,
              fontWeight: primary ? FontWeight.w500 : FontWeight.w400,
              color: primary ? HmColors.textSecondary : HmColors.textTertiary,
            ),
          ),
          SizedBox(height: primary ? 4 : 2),
          Text.rich(
            TextSpan(
              text: value,
              style: primary
                  ? TextStyle(
                      fontSize: 42,
                      height: 1.0,
                      letterSpacing: -1.0,
                      fontWeight: FontWeight.w300,
                      color: HmColors.text,
                      fontFeatures: HmType.recordingDigits,
                    )
                  : TextStyle(
                      fontSize: 14.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: HmColors.text,
                      fontFeatures: HmType.recordingDigits,
                    ),
              children: [
                if (unit.isNotEmpty)
                  TextSpan(
                    text: ' $unit',
                    style: TextStyle(
                      fontSize: primary ? 11.5 : 10.5,
                      fontWeight: FontWeight.w400,
                      color: HmColors.textTertiary,
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      );
}

class TodayHealthEventTile extends StatelessWidget {
  const TodayHealthEventTile({super.key, required this.health, required this.day, required this.event});

  final Es100HealthController health;
  final DateTime day;
  final TodayHealthEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final dateFormat = OmiDateFormat.of(context);
    final sleep = event.page == HmHealthPage.sleep;
    final readAt = event.activityReadAt;
    final minutes = event.minutes;
    // Activity already includes its read or milestone time in the detail line.
    final time = event.time;
    final facts = [
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          time != null &&
          time != readAt &&
          time != event.stepGoalAt &&
          time != event.activeGoalAt)
        dateFormat.time(time.toLocal()),
      if (event.sleepEfficiency case final efficiency?) chinese ? '睡眠效率 $efficiency%' : '$efficiency% sleep efficiency',
      if (event.steps case final steps?)
        chinese
            ? '步数 ${MaterialLocalizations.of(context).formatDecimal(steps)}'
            : '${MaterialLocalizations.of(context).formatDecimal(steps)} steps',
      if (event.calories case final calories?) calories,
    ];
    Future<void> open() async {
      health.selectDay(day);
      await routeToPage(context, Es100HealthDetailPage(controller: health, page: event.page));
    }

    return Padding(
      padding: const EdgeInsets.only(top: OmiSpacing.xs),
      child: HmCard(
        corners: HmCard.radiusMd,
        padding: EdgeInsets.zero,
        child: HmRow(
          icon: sleep ? Icons.bedtime_rounded : Icons.directions_run_rounded,
          color: sleep ? HmColors.primary : HmColors.warning,
          title: switch ((sleep, minutes)) {
            (true, final value?) => chinese
                ? '醒来 · 睡眠 ${OmiDuration.compact(value * 60, l10n)}'
                : 'Woke up · ${OmiDuration.compact(value * 60, l10n)} asleep',
            (false, final value?) => chinese
                ? '活动 · 估算 $value/${health.goals.minutes} 分钟'
                : 'Activity · est. $value/${health.goals.minutes} min',
            (true, null) => chinese ? '醒来' : 'Woke up',
            (false, null) => l10n.activity,
          },
          subtitle: [
            ...facts,
            if (event.stepGoalAt case final at?)
              chinese ? '${dateFormat.time(at)} 步数达标' : 'Step goal reached at ${dateFormat.time(at)}',
            if (event.activeGoalAt case final at?)
              chinese ? '${dateFormat.time(at)} 估算活动分钟达标' : 'Estimated activity goal reached at ${dateFormat.time(at)}',
            if (readAt != null) chinese ? '截至 ${dateFormat.dateTime(readAt)}' : 'As of ${dateFormat.dateTime(readAt)}',
          ].join(' · '),
          onTap: open,
        ),
      ),
    );
  }
}

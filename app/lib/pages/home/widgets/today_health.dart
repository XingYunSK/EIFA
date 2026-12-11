import 'package:flutter/material.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_charts.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/services/es100/recording_sync.dart';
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

class TodayHealthOverview extends StatelessWidget {
  const TodayHealthOverview({
    super.key,
    required this.health,
    required this.day,
    this.conversations = const [],
    this.onOpenSettings,
  });

  final Es100HealthController health;
  final DateTime day;
  final List<ServerConversation> conversations;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final record = health.recordFor(day);
    final data = record?.data;
    final heart = data?.samplesFor(Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
    final stress = data?.readings[Es100HealthMetric.stress]?.value;
    final sleep = int.tryParse(data?.readings[Es100HealthMetric.sleep]?.value ?? '');
    final window = hmDayWindow(day);
    final dates = OmiDateFormat.of(context);
    final recordings = conversations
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
    final chart = HmTrendPainter(
      samples: heart,
      color: HmColors.primaryFill,
      start: window.start,
      end: chartEnd,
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
                        title: Text(presentableConversationTitle(item.recording)),
                        subtitle: Text(tick(item.timestamp)),
                        onTap: () => Navigator.of(sheetContext).pop(item),
                      ),
                  ],
                ),
              ),
            );
      if (context.mounted && selected != null) {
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
    }

    return HmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: OmiSpacing.xs,
            children: [
              Wrap(
                spacing: OmiSpacing.sm,
                runSpacing: OmiSpacing.xs,
                children: [
                  if (stress == null && sleep == null) Text(l10n.categoryHealth, style: HmType.cardTitle),
                  if (stress != null) _TodayHealthReading(label: l10n.es100Stress, value: stress),
                  if (sleep != null)
                    _TodayHealthReading(
                      label: l10n.es100Sleep,
                      value: OmiDuration.compact(sleep * 60, l10n),
                      color: HmColors.recordingLink,
                    ),
                ],
              ),
              TextButton(
                onPressed: () {
                  health.selectDay(day);
                  routeToPage(
                    context,
                    Es100HealthPage(active: true, controller: health, onOpenSettings: onOpenSettings),
                  );
                },
                style: TextButton.styleFrom(
                  foregroundColor: HmColors.recordingLink,
                  padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs),
                  minimumSize: const Size(44, 44),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(chinese ? '健康详情' : 'Health details'),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
              ),
            ],
          ),
          if (heart.isNotEmpty || recordings.isNotEmpty) ...[
            if (heart.isEmpty) Text(chinese ? '暂无心率采样' : 'No heart rate samples', style: HmType.caption),
            const SizedBox(height: OmiSpacing.sm),
            HmChart(
              height: 76,
              painter: chart,
              labels: [tick(window.start), tick((window.start + chartEnd) ~/ 2), tick(chartEnd)],
              overlay: LayoutBuilder(builder: (context, constraints) {
                const target = 44.0;
                final size = constraints.biggest;
                if (size.width < target || size.height < target) return const SizedBox.shrink();
                Offset point(_RecordingMarker item) {
                  if (item.heart case final sample?) return chart.pointFor(sample, size);
                  return Offset(size.width * (item.timestamp - window.start) / (chartEnd - window.start),
                      size.height - OmiSpacing.xs);
                }

                double markerLeft(_RecordingMarker item) =>
                    (point(item).dx - target / 2).clamp(0.0, size.width - target);
                final groups = <List<_RecordingMarker>>[];
                for (final item in markers) {
                  if (groups.isEmpty || markerLeft(item) - markerLeft(groups.last.first) >= target) {
                    groups.add([item]);
                  } else {
                    groups.last.add(item);
                  }
                }
                return Stack(
                  children: [
                    for (final group in groups)
                      for (final item in [group.first])
                        Positioned(
                          left: group.length == 1
                              ? (point(item).dx - 7).clamp(0.0, size.width - 14)
                              : (point(item).dx - 11).clamp(0.0, size.width - 22),
                          top: group.length == 1
                              ? (point(item).dy - 7).clamp(0.0, size.height - 14)
                              : (point(item).dy - 9).clamp(0.0, size.height - 18),
                          child: IgnorePointer(
                            child: Container(
                              width: group.length == 1 ? 14 : 22,
                              height: group.length == 1 ? 14 : 18,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: OmiRadius.pillAll,
                                color: group.length > 1
                                    ? HmColors.primarySoft
                                    : item.heart == null
                                        ? HmColors.card
                                        : (item.heart?.timestamp == peak?.timestamp
                                            ? HmColors.recordingHeartTrace
                                            : HmColors.mint),
                                border: Border.all(
                                  color:
                                      group.length > 1 || item.heart == null ? HmColors.recordingLink : HmColors.card,
                                  width: group.length > 1 ? 1 : 2,
                                ),
                              ),
                              child: group.length == 1
                                  ? null
                                  : Text(
                                      group.length > 9 ? '9+' : '${group.length}',
                                      style: HmType.caption.copyWith(
                                          fontSize: 9, color: HmColors.recordingLink, fontWeight: FontWeight.w700),
                                    ),
                            ),
                          ),
                        ),
                    for (final group in groups)
                      Positioned(
                        left: markerLeft(group.first),
                        top: 0,
                        bottom: 0,
                        width: target,
                        child: Semantics(
                          button: true,
                          label: group.length == 1
                              ? '${tick(group.first.timestamp)} · ${presentableConversationTitle(group.first.recording)}'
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
          ],
          if (recordings.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(top: OmiSpacing.sm),
              child: Row(
                children: [
                  for (final item in markers)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                      child: ActionChip(
                        backgroundColor: item.heart == null ? HmColors.track : HmColors.primarySoft,
                        side: BorderSide.none,
                        onPressed: () => openRecordings([item]),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text(
                            [
                              tick(item.timestamp),
                              presentableConversationTitle(item.recording),
                              if (item.heart case final sample?) '${sample.value} BPM',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: HmType.caption.copyWith(
                              color: item.heart == null ? HmColors.textSecondary : HmColors.recordingLink,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (record != null && record.data.readings.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: OmiSpacing.xs),
              child: Text(
                chinese
                    ? '健康数据读取于 ${OmiDateFormat.of(context).dateTime(record.readAt)}'
                    : 'Health data read on ${OmiDateFormat.of(context).dateTime(record.readAt)}',
                style: HmType.caption,
              ),
            ),
          if (health.device case final device?)
            ValueListenableBuilder<Es100RecordingImport?>(
              valueListenable: es100RecordingImports,
              builder: (context, _, child) {
                final importedAt = lastEs100RecordingImport(device);
                if (importedAt == null) return const SizedBox.shrink();
                final time = OmiDateFormat.of(context).dateTime(importedAt);
                return Padding(
                  padding: const EdgeInsets.only(top: OmiSpacing.xs),
                  child: Text(
                    chinese ? '手环录音最近同步到手机 · $time' : 'Last band recording synced to phone · $time',
                    style: HmType.caption,
                  ),
                );
              },
            ),
          if (health.loadingFor(day)) const LinearProgressIndicator(),
          if (!health.loadingFor(day) && (health.errorFor(day) != null || (data?.errors.isNotEmpty ?? false)))
            OmiErrorState(
              message: chinese ? '手环健康数据同步失败' : 'Could not sync health data from the band',
              onRetry: health.connected ? () => health.refreshDay(day) : null,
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
  const _TodayHealthReading({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(
          text: '$label ',
          children: [TextSpan(text: value, style: HmType.cardTitle.copyWith(color: color))],
        ),
        style: HmType.secondary,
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
    final facts = [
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
      padding: const EdgeInsets.only(top: OmiSpacing.sm),
      child: HmCard(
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

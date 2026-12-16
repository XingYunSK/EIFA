import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/preferences.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/es100/health_charts.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Daily goals for the activity rings. The band reports no goals of its own.
const kHmStepGoal = 8000;
const kHmCalorieGoal = 300;
const kHmActiveMinuteGoal = 30;

typedef Es100ActivityGoals = ({int steps, int calories, int minutes});
const defaultEs100ActivityGoals = (steps: kHmStepGoal, calories: kHmCalorieGoal, minutes: kHmActiveMinuteGoal);

/// A minute counts as active at light-to-moderate cadence or an elevated heart rate. This is an
/// estimate from the band's per-minute samples, not a reading the band reports.
const _activeStepsPerMinute = 25;
const _activeHeartRate = 95;

enum HmHealthPage {
  activity,
  sleep,
  heart,
  hrv,
  oxygen,
  bloodPressure,
  stress,
  mood;

  bool get enabled => switch (this) {
        activity => Es100HealthMetric.steps.enabled || Es100HealthMetric.calories.enabled,
        sleep => Es100HealthMetric.sleep.enabled,
        heart => Es100HealthMetric.heart.enabled,
        hrv => Es100HealthMetric.hrv.enabled,
        oxygen => Es100HealthMetric.oxygen.enabled,
        bloodPressure => Es100HealthMetric.bloodPressure.enabled,
        stress => Es100HealthMetric.stress.enabled,
        mood => Es100HealthMetric.mood.enabled,
      };
}

bool get es100ActiveMinutesEnabled => Es100HealthMetric.steps.enabled && Es100HealthMetric.heart.enabled;

/// What one metric looks like on the dashboard and on its own page.
typedef _MetricSpec = ({
  Es100HealthMetric metric,
  String title,
  String unit,
  IconData icon,
  Color color,
  HmTrendStyle style,
});

_MetricSpec _spec(BuildContext context, HmHealthPage page) {
  final l10n = context.l10n;
  final chinese = Localizations.localeOf(context).languageCode == 'zh';
  return switch (page) {
    HmHealthPage.activity => (
        metric: Es100HealthMetric.steps,
        title: l10n.activity,
        unit: '',
        icon: Icons.directions_run_rounded,
        color: HmColors.steps,
        style: HmTrendStyle.bars,
      ),
    HmHealthPage.heart => (
        metric: Es100HealthMetric.heart,
        title: chinese ? '心率' : 'Heart rate',
        unit: 'BPM',
        icon: Icons.favorite_rounded,
        color: HmColors.heart,
        style: HmTrendStyle.line,
      ),
    HmHealthPage.hrv => (
        metric: Es100HealthMetric.hrv,
        title: chinese ? '心率变异性' : 'Heart rate variability',
        unit: 'ms',
        icon: Icons.monitor_heart_rounded,
        color: HmColors.hrv,
        style: HmTrendStyle.line,
      ),
    HmHealthPage.oxygen => (
        metric: Es100HealthMetric.oxygen,
        title: l10n.es100BloodOxygen,
        unit: '%',
        icon: Icons.water_drop_rounded,
        color: HmColors.oxygen,
        style: HmTrendStyle.line,
      ),
    HmHealthPage.bloodPressure => (
        metric: Es100HealthMetric.bloodPressure,
        title: l10n.es100BloodPressure,
        unit: 'mmHg',
        icon: Icons.speed_rounded,
        color: HmColors.bloodPressure,
        style: HmTrendStyle.range,
      ),
    HmHealthPage.stress => (
        metric: Es100HealthMetric.stress,
        title: l10n.es100Stress,
        unit: '',
        icon: Icons.self_improvement_rounded,
        color: HmColors.stress,
        style: HmTrendStyle.bars,
      ),
    HmHealthPage.mood => (
        metric: Es100HealthMetric.mood,
        title: l10n.es100Mood,
        unit: '',
        icon: Icons.sentiment_satisfied_alt_rounded,
        color: HmColors.mood,
        style: HmTrendStyle.bars,
      ),
    HmHealthPage.sleep => (
        metric: Es100HealthMetric.sleep,
        title: l10n.es100Sleep,
        unit: '',
        icon: Icons.bedtime_rounded,
        color: HmColors.sleep,
        style: HmTrendStyle.bars,
      ),
  };
}

String _clock(BuildContext context, int timestamp) => MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(timestamp * 1000)),
      alwaysUse24HourFormat: true,
    );

String es100MoodLabel(BuildContext context, int? value) => switch (value) {
      1 => context.l10n.es100MoodLow,
      2 => context.l10n.es100MoodNeutral,
      3 => context.l10n.es100MoodPositive,
      _ => '--',
    };

/// The latest value of [metric], without its unit.
String _latest(BuildContext context, Es100HealthSnapshot? snapshot, Es100HealthMetric metric) {
  final samples = snapshot?.samplesFor(metric) ?? const [];
  if (samples.isEmpty) return '--';
  final last = samples.last;
  return switch (metric) {
    Es100HealthMetric.mood => es100MoodLabel(context, last.value),
    Es100HealthMetric.bloodPressure => '${last.value}/${last.secondary ?? '--'}',
    _ => '${last.value}',
  };
}

int? _number(String? value) => value == null ? null : double.tryParse(value.split(' ').first)?.round();

typedef HmReadinessBreakdown = ({
  int score,
  int? sleepScore,
  int? sleepMinutes,
  int? sleepEfficiency,
  int? stressScore,
  int? stressValue,
  int? hrvScore,
  int? hrvValue,
  int? heartScore,
  int? heartValue,
  int? moodValue,
});

/// Computes a 0..100 daily readiness score and per-signal breakdown from available physiological data.
/// Returns `null` when no sleep, stress, HRV, or heart rate readings/samples exist.
HmReadinessBreakdown? hmDailyReadinessBreakdown(Es100HealthSnapshot? snapshot) {
  if (snapshot == null) return null;

  final sleepSegments = snapshot.sleep;
  final sleepEfficiency = hmSleepEfficiency(sleepSegments);
  final readingSleepMinutes = _number(snapshot.readings[Es100HealthMetric.sleep]?.value);
  final segmentSleepMinutes = sleepSegments.isEmpty
      ? null
      : sleepSegments
          .where((segment) => hmSleepStage(segment.stage) != HmSleepStage.awake)
          .fold<int>(0, (sum, segment) => sum + segment.minutes);
  final sleepMinutes = segmentSleepMinutes ?? readingSleepMinutes;

  final stressValue = snapshot.samplesFor(Es100HealthMetric.stress).lastOrNull?.value ??
      _number(snapshot.readings[Es100HealthMetric.stress]?.value);
  final hrvValue = snapshot.samplesFor(Es100HealthMetric.hrv).lastOrNull?.value ??
      _number(snapshot.readings[Es100HealthMetric.hrv]?.value);
  final heartValue = snapshot.samplesFor(Es100HealthMetric.heart).lastOrNull?.value ??
      _number(snapshot.readings[Es100HealthMetric.heart]?.value);
  final moodValue = snapshot.samplesFor(Es100HealthMetric.mood).lastOrNull?.value ??
      _number(snapshot.readings[Es100HealthMetric.mood]?.value);

  final hasSleep = sleepEfficiency != null || (sleepMinutes != null && sleepMinutes > 0);
  final hasStress = stressValue != null && stressValue >= 0;
  final hasHrv = hrvValue != null && hrvValue > 0;
  final hasHeart = heartValue != null && heartValue > 0;

  if (!hasSleep && !hasStress && !hasHrv && !hasHeart) return null;

  final components = <({double score, double weight})>[];

  int? sleepScore;
  if (hasSleep) {
    final raw = sleepEfficiency != null
        ? sleepEfficiency - (sleepMinutes != null && sleepMinutes < 360 ? ((360 - sleepMinutes) / 360) * 18 : 0.0)
        : (sleepMinutes! / 450) * 92;
    sleepScore = raw.clamp(25, 98).round();
    components.add((score: sleepScore.toDouble(), weight: 0.35));
  }

  int? stressScore;
  if (hasStress) {
    stressScore = (100 - stressValue).clamp(0, 100);
    components.add((score: stressScore.toDouble(), weight: 0.30));
  }

  int? hrvScore;
  if (hasHrv) {
    hrvScore = (((hrvValue - 15) / 65) * 100).clamp(35, 98).round();
    components.add((score: hrvScore.toDouble(), weight: 0.20));
  }

  int? heartScore;
  if (hasHeart) {
    final double rawHeart;
    if (heartValue >= 50 && heartValue <= 70) {
      rawHeart = 88;
    } else if (heartValue > 70) {
      rawHeart = 88 - (heartValue - 70) * 0.7;
    } else {
      rawHeart = 88 - (50 - heartValue) * 1.1;
    }
    heartScore = rawHeart.clamp(35, 92).round();
    components.add((score: heartScore.toDouble(), weight: 0.20));
  }

  final totalWeight = components.fold<double>(0, (sum, c) => sum + c.weight);
  var weighted = components.fold<double>(0, (sum, c) => sum + c.score * c.weight) / totalWeight;

  final validMood = moodValue != null && moodValue >= 1 && moodValue <= 3 ? moodValue : null;
  if (validMood != null) {
    weighted += switch (validMood) {
      1 => -4.0,
      3 => 4.0,
      _ => 0.0,
    };
  }

  return (
    score: weighted.round().clamp(0, 100),
    sleepScore: sleepScore,
    sleepMinutes: sleepMinutes,
    sleepEfficiency: sleepEfficiency,
    stressScore: stressScore,
    stressValue: hasStress ? stressValue : null,
    hrvScore: hrvScore,
    hrvValue: hasHrv ? hrvValue : null,
    heartScore: heartScore,
    heartValue: hasHeart ? heartValue : null,
    moodValue: validMood,
  );
}

/// Computes a 0..100 daily readiness score from available sleep, stress, HRV, heart rate, and mood.
int? hmDailyReadinessScore(Es100HealthSnapshot? snapshot) => hmDailyReadinessBreakdown(snapshot)?.score;

/// Presents the daily readiness and physiology breakdown sheet, optionally explaining the
/// latest heart rate reading when opened from the Home health overview card.
Future<void> showHmReadinessSheet(
  BuildContext context, {
  required Es100HealthSnapshot? snapshot,
  required ValueChanged<HmHealthPage> onOpen,
  int? latestHeart,
  bool showHeartExplain = false,
  VoidCallback? onOpenAllHealth,
}) {
  final l10n = context.l10n;
  final chinese = Localizations.localeOf(context).languageCode == 'zh';
  final breakdown = hmDailyReadinessBreakdown(snapshot);
  final heartValue =
      latestHeart ?? breakdown?.heartValue ?? snapshot?.samplesFor(Es100HealthMetric.heart).lastOrNull?.value;
  final steps = _number(snapshot?.readings[Es100HealthMetric.steps]?.value);
  final hasSubMetrics = breakdown != null || steps != null;

  return showOmiSheet<void>(
    context: context,
    title: showHeartExplain ? (chinese ? '今日健康' : 'Today’s health') : (chinese ? '今日状态' : 'Daily readiness'),
    builder: (sheetContext) {
      final statusLabel = breakdown == null
          ? null
          : switch (breakdown.score) {
              >= 80 => chinese ? '状态饱满 · 适合推进重要事项' : 'Well rested · Ready for demanding focus',
              >= 60 => chinese ? '状态平稳 · 保持规律作息与活动' : 'Steady · Balanced pace recommended',
              _ => chinese ? '负荷偏高 · 建议留出休息与恢复时间' : 'Under load · Prioritize rest and recovery',
            };
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: OmiSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            HmCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showHeartExplain && heartValue != null) ...[
                    Row(
                      children: [
                        const Icon(Icons.favorite_rounded, size: 15, color: HmColors.heart),
                        const SizedBox(width: 6),
                        Text(
                          chinese ? '最近心率' : 'Latest heart rate',
                          style: HmType.secondary.copyWith(color: HmColors.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: OmiSpacing.xxs),
                    HmValue(['$heartValue', 'BPM'], size: 32),
                    const SizedBox(height: OmiSpacing.xxs),
                    Text(
                      chinese ? '来自手环最近一次心率采样读数' : 'From the band’s latest heart rate sample.',
                      style: HmType.caption,
                    ),
                    const SizedBox(height: OmiSpacing.sm),
                    Divider(height: 1, thickness: 0.5, color: HmColors.glassHairline),
                    const SizedBox(height: OmiSpacing.sm),
                  ],
                  if (breakdown != null) ...[
                    if (showHeartExplain && heartValue != null) ...[
                      Text(
                        chinese ? '今日状态评分' : 'Daily readiness score',
                        style: HmType.secondary.copyWith(color: HmColors.textSecondary),
                      ),
                      const SizedBox(height: OmiSpacing.xxs),
                    ],
                    HmValue(['${breakdown.score}', '/ 100'], size: showHeartExplain && heartValue != null ? 30 : 34),
                    const SizedBox(height: OmiSpacing.xxs),
                    Text(statusLabel!, style: HmType.secondary.copyWith(color: HmColors.text)),
                    const SizedBox(height: OmiSpacing.xxs),
                    Text(
                      chinese
                          ? '综合今日可用的睡眠、压力、HRV、心率与情绪信号计算。'
                          : 'Calculated from today’s available sleep, stress, HRV, heart rate, and mood signals.',
                      style: HmType.caption,
                    ),
                  ] else ...[
                    Text(
                      chinese
                          ? '同步睡眠、压力、HRV 或心率数据后，将自动计算今日状态评分。'
                          : 'Sync sleep, stress, HRV, or heart rate data to calculate today’s readiness score.',
                      style: HmType.secondary,
                    ),
                  ],
                ],
              ),
            ),
            if (hasSubMetrics)
              HmGroup(children: [
                if (breakdown?.sleepScore != null)
                  HmRow(
                    title: chinese ? '睡眠质量' : 'Sleep quality',
                    icon: Icons.bedtime_rounded,
                    color: HmColors.sleep,
                    value: [
                      if (breakdown!.sleepMinutes != null) OmiDuration.compact(breakdown.sleepMinutes! * 60, l10n),
                      if (breakdown.sleepEfficiency != null) '${breakdown.sleepEfficiency}%',
                    ].join(' · '),
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.sleep);
                    },
                  ),
                if (breakdown?.stressScore != null)
                  HmRow(
                    title: l10n.es100Stress,
                    icon: Icons.self_improvement_rounded,
                    color: HmColors.stress,
                    value: '${breakdown!.stressValue}',
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.stress);
                    },
                  ),
                if (breakdown?.hrvScore != null)
                  HmRow(
                    title: 'HRV',
                    icon: Icons.monitor_heart_rounded,
                    color: HmColors.hrv,
                    value: '${breakdown!.hrvValue} ms',
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.hrv);
                    },
                  ),
                if (breakdown?.heartScore != null)
                  HmRow(
                    title: chinese ? '心率' : 'Heart rate',
                    icon: Icons.favorite_rounded,
                    color: HmColors.heart,
                    value: '${breakdown!.heartValue} BPM',
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.heart);
                    },
                  ),
                if (breakdown?.moodValue != null)
                  HmRow(
                    title: l10n.es100Mood,
                    icon: Icons.sentiment_satisfied_alt_rounded,
                    color: HmColors.mood,
                    value: es100MoodLabel(sheetContext, breakdown!.moodValue),
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.mood);
                    },
                  ),
                if (steps != null)
                  HmRow(
                    title: chinese ? '步数' : 'Steps',
                    icon: Icons.directions_run_rounded,
                    color: HmColors.steps,
                    value: MaterialLocalizations.of(sheetContext).formatDecimal(steps),
                    valueColor: HmColors.text,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      onOpen(HmHealthPage.activity);
                    },
                  ),
              ]),
            if (onOpenAllHealth != null) ...[
              const SizedBox(height: OmiSpacing.xs),
              OmiButton.secondary(
                key: const Key('readiness_view_all_health'),
                label: chinese ? '查看完整健康数据 →' : 'View all health data →',
                expand: true,
                onPressed: () {
                  Navigator.pop(sheetContext);
                  onOpenAllHealth();
                },
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Minutes of the day with active steps, elevated heart rate, or active calorie expenditure.
int? hmEstimatedActiveMinutes(Es100HealthSnapshot snapshot) {
  final times = hmActiveMinuteTimes(snapshot);
  if (times != null && times.isNotEmpty) return times.length;
  if (snapshot.errors.containsKey(Es100HealthMetric.steps) || snapshot.errors.containsKey(Es100HealthMetric.heart)) {
    return null;
  }
  final activeKcal = (snapshot.activeCaloriesMilliKcal ?? 0) / 1000;
  if (activeKcal >= 5) return math.max(1, (activeKcal / 4).round());
  final stepSamples = snapshot.samplesFor(Es100HealthMetric.steps);
  final totalSteps = stepSamples.isNotEmpty
      ? stepSamples.fold<int>(0, (sum, sample) => sum + sample.value)
      : (_number(snapshot.readings[Es100HealthMetric.steps]?.value) ?? 0);
  if (totalSteps >= 40) return math.max(1, (totalSteps / 60).round());
  return times == null ? null : 0;
}

/// Earliest qualifying sample in each active minute, in chronological order.
List<int>? hmActiveMinuteTimes(Es100HealthSnapshot snapshot) {
  if (!es100ActiveMinutesEnabled) return null;
  if (snapshot.errors.containsKey(Es100HealthMetric.steps) || snapshot.errors.containsKey(Es100HealthMetric.heart)) {
    return null;
  }
  final steps = snapshot.samplesFor(Es100HealthMetric.steps);
  final heart = snapshot.samplesFor(Es100HealthMetric.heart);
  if (steps.isEmpty && heart.isEmpty) return null;
  final minutes = <int, int>{};
  void addSamples(List<Es100HealthSample> samples, int threshold) {
    for (final sample in samples) {
      if (sample.value < threshold) continue;
      final timestamp = sample.timestamp;
      minutes.update(timestamp ~/ 60, (existing) => math.min(existing, timestamp), ifAbsent: () => timestamp);
    }
  }

  addSamples(steps, _activeStepsPerMinute);
  addSamples(heart, _activeHeartRate);
  return minutes.values.toList()..sort();
}

/// Big number with a small unit after it: "6 小时 47 分钟".
class HmValue extends StatelessWidget {
  const HmValue(this.parts, {super.key, this.size = 30, this.color});

  /// Alternating value / unit; an empty unit is skipped.
  final List<String> parts;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          for (var index = 0; index < parts.length; index++)
            if (parts[index].isNotEmpty)
              TextSpan(
                text: index.isEven ? parts[index] : ' ${parts[index]} ',
                style: index.isEven
                    ? HmType.display.copyWith(fontSize: size, color: color ?? HmColors.text, height: 1.1)
                    : HmType.unit.copyWith(fontSize: size * .42),
              ),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
}

String _hmText(BuildContext context, String chinese, String english) =>
    Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

/// Continuous heart rate, sleep stages, activity rings and additional readings.
class Es100HealthDashboard extends StatelessWidget {
  const Es100HealthDashboard({
    super.key,
    required this.snapshot,
    required this.day,
    required this.controller,
    required this.onOpen,
    this.goals = defaultEs100ActivityGoals,
  });

  final Es100HealthSnapshot? snapshot;
  final DateTime day;
  final Es100HealthController controller;
  final ValueChanged<HmHealthPage> onOpen;
  final Es100ActivityGoals goals;

  @override
  Widget build(BuildContext context) {
    final window = hmDayWindow(day);
    final otherMetrics = const [
      HmHealthPage.hrv,
      HmHealthPage.oxygen,
      HmHealthPage.bloodPressure,
      HmHealthPage.stress,
      HmHealthPage.mood,
    ].where((metric) => metric.enabled);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (HmHealthPage.heart.enabled)
          _HeartCard(
            key: ValueKey((HmHealthPage.heart, day)),
            snapshot: snapshot,
            window: window,
            controller: controller,
            onTap: () => onOpen(HmHealthPage.heart),
          ),
        if (HmHealthPage.sleep.enabled)
          _SleepCard(
              key: ValueKey((HmHealthPage.sleep, day)), snapshot: snapshot, onTap: () => onOpen(HmHealthPage.sleep)),
        if (HmHealthPage.activity.enabled)
          _ActivityCard(
            key: ValueKey((HmHealthPage.activity, day)),
            snapshot: snapshot,
            goals: goals,
            onTap: () => onOpen(HmHealthPage.activity),
          ),
        if (otherMetrics.isNotEmpty) HmSectionTitle(_hmText(context, '更多健康数据', 'More health data')),
        if (otherMetrics.isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(16) > 22 ? 1 : 2;
              const gap = OmiSpacing.sm;
              final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                children: [
                  for (final page in otherMetrics)
                    SizedBox(
                      width: width,
                      child: _MetricTile(snapshot: snapshot, page: page, window: window, onTap: () => onOpen(page)),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ActivityCard extends StatefulWidget {
  const _ActivityCard({super.key, required this.snapshot, required this.goals, this.onTap});
  final Es100ActivityGoals goals;

  final Es100HealthSnapshot? snapshot;
  final VoidCallback? onTap;

  @override
  State<_ActivityCard> createState() => _ActivityCardState();
}

class _ActivityCardState extends State<_ActivityCard> {
  int? _highlightedIndex;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final snapshot = widget.snapshot;
    final goals = widget.goals;
    final numbers = MaterialLocalizations.of(context);
    final steps = _number(snapshot?.readings[Es100HealthMetric.steps]?.value);
    final calories = _number(snapshot?.readings[Es100HealthMetric.calories]?.value);
    final active = snapshot == null ? null : hmEstimatedActiveMinutes(snapshot);
    final minutesUnit = chinese ? '分钟' : 'min';
    final title = AppBrand.chinaRelease ? l10n.activity : (chinese ? '活动三环' : 'Activity rings');
    final metrics = [
      if (Es100HealthMetric.steps.enabled)
        (chinese ? '步数' : 'Steps', steps, goals.steps, '', HmColors.mint, HmColors.methodologyInk),
      if (Es100HealthMetric.calories.enabled)
        (
          l10n.es100TodayCalories,
          calories,
          goals.calories,
          chinese ? '千卡' : 'kcal',
          HmColors.scheduleSelected,
          HmColors.recordingPeak
        ),
      if (es100ActiveMinutesEnabled)
        (
          chinese ? '活动时长（估算）' : 'Estimated active minutes',
          active,
          goals.minutes,
          minutesUnit,
          HmColors.primaryFill,
          HmColors.recordingLink
        ),
    ];
    final rings = ExcludeSemantics(
      child: SizedBox.square(
        dimension: 138,
        child: CustomPaint(
          painter: HmRingsPainter(
            [for (final (_, value, goal, _, color, _) in metrics) (progress: (value ?? 0) / goal, color: color)],
            highlightedIndex: _highlightedIndex,
          ),
          child: Center(
            child: SizedBox(
              width: 42,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.activity, style: OmiType.caption.copyWith(color: HmColors.textTertiary)),
                    HmValue([active?.toString() ?? '—', chinese ? '分' : 'min'], size: 19),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final legend = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (label, value, goal, unit, _, ink)) in metrics.indexed)
          Semantics(
            button: true,
            selected: index == _highlightedIndex,
            child: InkWell(
              borderRadius: OmiRadius.mdAll,
              onTap: () => setState(() => _highlightedIndex = index == _highlightedIndex ? null : index),
              child: Ink(
                decoration: BoxDecoration(
                  color: index == _highlightedIndex ? HmColors.track : Colors.transparent,
                  borderRadius: OmiRadius.mdAll,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs, vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(label, style: HmType.caption.copyWith(color: ink, fontWeight: FontWeight.w600)),
                        Text.rich(TextSpan(children: [
                          TextSpan(text: value == null ? '—' : numbers.formatDecimal(value), style: HmType.cardTitle),
                          TextSpan(text: ' /${numbers.formatDecimal(goal)} $unit'.trimRight(), style: HmType.caption),
                        ])),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return HmCard(
      padding: const EdgeInsets.all(OmiSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.directions_run_rounded, size: 18, color: HmColors.methodologyInk),
              const SizedBox(width: OmiSpacing.xs),
              Expanded(child: Text(title, style: HmType.cardTitle)),
              if (widget.onTap case final open?)
                TextButton.icon(
                  onPressed: open,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.chevron_right_rounded, size: 16),
                  label: Text(chinese ? '详单' : 'Details'),
                  style: TextButton.styleFrom(foregroundColor: HmColors.recordingLink),
                ),
            ],
          ),
          const SizedBox(height: OmiSpacing.sm),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 270 || MediaQuery.textScalerOf(context).scale(16) > 22) {
                return Column(children: [rings, const SizedBox(height: OmiSpacing.sm), legend]);
              }
              return Row(children: [rings, const SizedBox(width: OmiSpacing.md), Expanded(child: legend)]);
            },
          ),
          const SizedBox(height: OmiSpacing.sm),
          Text(
            chinese
                ? '活动时长按每分钟步数（≥25 步）、心率（≥95 BPM）及活动消耗估算'
                : 'Active minutes are estimated from per-minute steps (≥25), heart rate (≥95 BPM), and active kcal.',
            style: HmType.caption,
          ),
        ],
      ),
    );
  }
}

class _SleepCard extends StatefulWidget {
  const _SleepCard({super.key, required this.snapshot, required this.onTap});

  final Es100HealthSnapshot? snapshot;
  final VoidCallback onTap;

  @override
  State<_SleepCard> createState() => _SleepCardState();
}

class _SleepCardState extends State<_SleepCard> {
  int? _selectedTime;

  @override
  Widget build(BuildContext context) {
    final minutes = _number(widget.snapshot?.readings[Es100HealthMetric.sleep]?.value);
    final segments = widget.snapshot?.sleep ?? const <Es100SleepSegment>[];
    final efficiency = hmSleepEfficiency(segments);
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final start = segments.firstOrNull?.timestamp;
    final end = start == null ? null : hmSleepEnd(segments);
    final selectedTime = _selectedTime;
    final selected = selectedTime == null
        ? null
        : segments.where((segment) {
            final segmentEnd = segment.timestamp + segment.minutes * Duration.secondsPerMinute;
            return selectedTime >= segment.timestamp && selectedTime < segmentEnd;
          }).firstOrNull;
    final selectedLabel = selected == null
        ? null
        : '${_clock(context, selected.timestamp)}–'
            '${_clock(context, selected.timestamp + selected.minutes * Duration.secondsPerMinute)}'
            ' · ${hmSleepLabel(hmSleepStage(selected.stage), chinese: chinese)}';
    return HmCard(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, 0, OmiSpacing.md, OmiSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HealthCardLink(
            title: chinese ? '睡眠分期' : 'Sleep stages',
            icon: Icons.bedtime_rounded,
            color: HmColors.recordingLink,
            onTap: widget.onTap,
            detail: selectedLabel ?? (efficiency == null ? null : '${chinese ? '效率' : 'Efficiency'} $efficiency%'),
          ),
          HmValue([minutes == null ? '—' : OmiDuration.compact(minutes * 60, l10n)], size: 28),
          const SizedBox(height: OmiSpacing.sm),
          if (start == null || end == null || end <= start)
            const _EmptyChart(height: 64)
          else
            HmChart(
              height: 64,
              painter: HmSleepPainter(segments),
              labels: [_clock(context, start), _clock(context, end)],
              overlay: HmChartScrubber(
                color: HmColors.recordingLink,
                marker: selected == null ? null : (selectedTime! - start) / (end - start),
                onSelect: (fraction) =>
                    setState(() => _selectedTime = (start + (end - start) * fraction).floor().clamp(start, end - 1)),
              ),
            ),
        ],
      ),
    );
  }
}

class _HeartCard extends StatefulWidget {
  const _HeartCard({
    super.key,
    required this.snapshot,
    required this.window,
    required this.controller,
    required this.onTap,
  });

  final Es100HealthSnapshot? snapshot;
  final ({int start, int end}) window;
  final Es100HealthController controller;
  final VoidCallback onTap;

  @override
  State<_HeartCard> createState() => _HeartCardState();
}

class _HeartCardState extends State<_HeartCard> {
  int? _selectedTime;

  @override
  Widget build(BuildContext context) {
    final samples = widget.snapshot?.samplesFor(Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
    final selected = samples.where((sample) => sample.timestamp == _selectedTime).firstOrNull;
    final reading = selected ?? samples.lastOrNull;
    final window = widget.window;
    final span = window.end - window.start;
    final label = _hmText(context, '24 小时心率', '24-hour heart rate');
    final detail = reading == null
        ? null
        : '${selected == null ? '${context.l10n.latest} ' : ''}${_clock(context, reading.timestamp)}';
    return HmCard(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, 0, OmiSpacing.md, OmiSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HealthCardLink(
            title: label,
            icon: Icons.favorite_rounded,
            color: HmColors.recordingPeak,
            detail: detail,
            onTap: widget.onTap,
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              HmValue([reading?.value.toString() ?? '—', 'BPM'], size: 30),
              if (selected != null)
                _SampleRecordingAction(
                  key: ValueKey(selected.timestamp),
                  timestamp: selected.timestamp,
                  controller: widget.controller,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: OmiSpacing.sm),
          if (samples.isEmpty)
            const _EmptyChart(height: 78)
          else
            HmChart(
              height: 78,
              painter: HmTrendPainter(
                samples: samples,
                color: HmColors.scheduleSelected,
                start: window.start,
                end: window.end,
                gridLines: 2,
              ),
              labels: [
                _clock(context, window.start),
                _clock(context, window.start + span ~/ 2),
                _clock(context, window.end - 1),
              ],
              overlay: HmChartScrubber(
                color: HmColors.recordingPeak,
                marker: selected == null ? null : (selected.timestamp - window.start) / span,
                onSelect: (fraction) {
                  final time = window.start + span * fraction;
                  final nearest = samples.reduce(
                    (left, right) => (left.timestamp - time).abs() <= (right.timestamp - time).abs() ? left : right,
                  );
                  if (_selectedTime != nearest.timestamp) setState(() => _selectedTime = nearest.timestamp);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HealthCardLink extends StatelessWidget {
  const _HealthCardLink(
      {required this.title, required this.icon, required this.color, required this.onTap, this.detail});

  final String title;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final String? detail;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: HmCard.radius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              spacing: OmiSpacing.xs,
              children: [
                Icon(icon, size: 17, color: color),
                Expanded(
                  child: Text(
                    title,
                    style: OmiType.subhead.copyWith(fontWeight: FontWeight.w600, color: HmColors.text),
                  ),
                ),
                if (detail case final value?)
                  Flexible(child: Text(value, textAlign: TextAlign.end, style: HmType.caption)),
                const Icon(Icons.chevron_right_rounded, size: 16, color: HmColors.textTertiary),
              ],
            ),
          ),
        ),
      );
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.snapshot, required this.page, required this.window, required this.onTap});

  final Es100HealthSnapshot? snapshot;
  final HmHealthPage page;
  final ({int start, int end}) window;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final spec = _spec(context, page);
    final samples = snapshot?.samplesFor(spec.metric) ?? const <Es100HealthSample>[];
    return HmCard(
      onTap: onTap,
      semanticLabel: spec.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(spec.icon, size: 18, color: spec.color),
              const SizedBox(width: 6),
              Expanded(child: Text(spec.title, style: HmType.secondary.copyWith(color: HmColors.text))),
            ],
          ),
          const SizedBox(height: OmiSpacing.xs),
          HmValue([_latest(context, snapshot, spec.metric), spec.unit], size: 24),
          Text(samples.isEmpty ? ' ' : _clock(context, samples.last.timestamp), style: HmType.caption),
          const SizedBox(height: OmiSpacing.xs),
          SizedBox(
            width: double.infinity,
            child: HmChart(
              height: 40,
              painter: HmTrendPainter(
                samples: samples,
                color: spec.color,
                start: window.start,
                end: window.end,
                style: spec.style,
              ),
              labels: const [],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyChart extends StatelessWidget {
  const _EmptyChart({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Center(child: Text(context.l10n.wrappedNoDataAvailable, style: HmType.caption)),
      );
}

// ---------------------------------------------------------------------------------------------
// Detail pages

class _SleepSummary {
  _SleepSummary(this.segments);

  final List<Es100SleepSegment> segments;

  static _SleepSummary? of(List<Es100SleepSegment> segments) => segments.isEmpty ? null : _SleepSummary(segments);

  int get start => segments.first.timestamp;
  int get end => hmSleepEnd(segments);
  int get inBedMinutes => (end - start) ~/ 60;

  int minutesIn(HmSleepStage stage) => segments
      .where((segment) => hmSleepStage(segment.stage) == stage)
      .fold(0, (sum, segment) => sum + segment.minutes);

  int get asleepMinutes =>
      HmSleepStage.values.where((stage) => stage != HmSleepStage.awake).fold(0, (sum, stage) => sum + minutesIn(stage));

  int get stagedMinutes => HmSleepStage.values.fold(0, (sum, stage) => sum + minutesIn(stage));

  int? get efficiency => inBedMinutes <= 0 ? null : (asleepMinutes * 100 / inBedMinutes).round().clamp(0, 100);
}

/// One metric for the selected day. The header picks the date, which moves the Health tab too.
class Es100HealthDetailPage extends StatelessWidget {
  const Es100HealthDetailPage({super.key, required this.controller, required this.page});

  final Es100HealthController controller;
  final HmHealthPage page;

  @override
  Widget build(BuildContext context) {
    if (!page.enabled) {
      return Scaffold(appBar: AppBar(leading: const OmiBackButton()));
    }
    final spec = _spec(context, page);
    final locale = MaterialLocalizations.of(context);
    return Scaffold(
      backgroundColor: HmColors.page,
      body: HmBackground(
        child: SafeArea(
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final snapshot = controller.record?.data;
              return RefreshIndicator(
                color: HmColors.primary,
                onRefresh: controller.refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: OmiSpacing.xxl),
                  children: [
                    Row(
                      children: [
                        const OmiBackButton(),
                        Expanded(
                          child: Column(
                            children: [
                              Semantics(header: true, child: Text(spec.title, style: HmType.section)),
                              Text(locale.formatFullDate(controller.day), style: HmType.caption),
                            ],
                          ),
                        ),
                        HmCircleButton(
                          icon: Icons.calendar_month_rounded,
                          tooltip: context.l10n.date,
                          onTap: () => controller.chooseDate(context),
                        ),
                      ],
                    ),
                    if (controller.error != null ||
                        (snapshot?.errors.containsKey(spec.metric) ?? false) ||
                        (page == HmHealthPage.activity &&
                            (snapshot?.errors.containsKey(Es100HealthMetric.calories) ?? false)))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                        child: HmCard(
                          child: OmiErrorState(message: context.l10n.failedTryAgain, onRetry: controller.refresh),
                        ),
                      ),
                    if (controller.loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                          child: OmiSpinner(size: OmiSpinnerSize.small),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
                      child: switch (page) {
                        HmHealthPage.activity =>
                          _ActivityCard(key: ValueKey(controller.day), snapshot: snapshot, goals: controller.goals),
                        HmHealthPage.sleep => _SleepDetail(snapshot: snapshot),
                        _ => _MetricDetail(
                            key: ValueKey(controller.day),
                            snapshot: snapshot,
                            spec: spec,
                            window: hmDayWindow(controller.day),
                            controller: controller,
                          ),
                      },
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

class _Stat extends StatelessWidget {
  const _Stat({required this.title, required this.value});

  final String title;
  final List<String> value;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: HmType.secondary),
          const SizedBox(height: 2),
          HmValue(value, size: 24),
        ],
      );
}

class _SleepDetail extends StatefulWidget {
  const _SleepDetail({required this.snapshot});

  final Es100HealthSnapshot? snapshot;

  @override
  State<_SleepDetail> createState() => _SleepDetailState();
}

class _SleepDetailState extends State<_SleepDetail> {
  /// Null shows the stages; otherwise that metric's readings over the night.
  Es100HealthMetric? _overlay;

  @override
  Widget build(BuildContext context) {
    final summary = _SleepSummary.of(widget.snapshot?.sleep ?? const []);
    final l10n = context.l10n;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    String hm(int minutes) => OmiDuration.compact(minutes * 60, l10n);
    List<String> hmParts(int? minutes) => [minutes == null ? '--' : OmiDuration.compact(minutes * 60, l10n)];
    final awake = summary?.minutesIn(HmSleepStage.awake);
    final overlays = <(Es100HealthMetric?, String, Color)>[
      (null, chinese ? '阶段' : 'Stages', HmColors.sleep),
      (Es100HealthMetric.heart, chinese ? '心率' : 'Heart rate', HmColors.heart),
      (Es100HealthMetric.hrv, chinese ? '心率变异性' : 'Heart rate variability', HmColors.hrv),
      (Es100HealthMetric.oxygen, context.l10n.es100BloodOxygen, HmColors.oxygen),
    ];
    final overlay = overlays.firstWhere((entry) => entry.$1 == _overlay);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.es100Sleep, style: HmType.secondary),
              HmValue(hmParts(summary?.asleepMinutes), size: 44, color: HmColors.sleep),
              const SizedBox(height: OmiSpacing.lg),
              Row(
                children: [
                  Expanded(
                      child: _Stat(title: chinese ? '卧床时间' : 'Time in bed', value: hmParts(summary?.inBedMinutes))),
                  Expanded(
                    child: _Stat(
                      title: chinese ? '睡眠效率' : 'Sleep efficiency',
                      value: [summary?.efficiency?.toString() ?? '--', '%'],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: OmiSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _Stat(
                      title: chinese ? '入睡 – 醒来' : 'Bedtime – wake time',
                      value: [
                        summary == null ? '--' : '${_clock(context, summary.start)}–${_clock(context, summary.end)}',
                      ],
                    ),
                  ),
                  Expanded(child: _Stat(title: chinese ? '清醒' : 'Awake', value: hmParts(awake))),
                ],
              ),
            ],
          ),
        ),
        HmCard(
          padding: const EdgeInsets.all(OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: OmiSpacing.md),
              if (summary == null)
                const _EmptyChart(height: 160)
              else
                SizedBox(
                  height: 160,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeSemantics(
                        child: CustomPaint(painter: HmSleepPainter(summary.segments, dimmed: _overlay != null)),
                      ),
                      if (_overlay case final metric?)
                        ExcludeSemantics(
                          child: CustomPaint(
                            painter: HmTrendPainter(
                              samples: widget.snapshot!.samplesFor(metric),
                              color: overlay.$3,
                              start: summary.start,
                              end: summary.end,
                              markers: true,
                              unit: metric == Es100HealthMetric.oxygen ? '%' : '',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (summary != null) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_clock(context, summary.start), style: HmType.caption),
                    Text(_clock(context, summary.end), style: HmType.caption),
                  ],
                ),
                const SizedBox(height: OmiSpacing.sm),
                Wrap(
                  spacing: OmiSpacing.md,
                  runSpacing: OmiSpacing.xxs,
                  children: [
                    for (final stage in HmSleepStage.values)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: hmSleepColor(stage),
                            borderRadius: const BorderRadius.all(Radius.circular(2)),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(hmSleepLabel(stage, chinese: chinese),
                            style: HmType.caption.copyWith(color: HmColors.textSecondary)),
                      ]),
                  ],
                ),
              ],
              const SizedBox(height: OmiSpacing.md),
              Wrap(
                spacing: OmiSpacing.xs,
                runSpacing: OmiSpacing.xs,
                children: [
                  for (final (metric, label, color) in overlays)
                    IgnorePointer(
                      ignoring: summary == null,
                      child: Opacity(
                        opacity: summary == null ? 0.5 : 1,
                        child: OmiFilterChip(
                          label: label,
                          selected: _overlay == metric,
                          selectedFill: color,
                          selectedInk: ThemeData.estimateBrightnessForColor(color) == Brightness.light
                              ? HmColors.primaryInk
                              : Colors.white,
                          idleFill: HmColors.track,
                          idleInk: HmColors.textSecondary,
                          onSelected: () {
                            if (summary != null) setState(() => _overlay = metric);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        HmSectionTitle(chinese ? '睡眠比例' : 'Sleep stages'),
        HmCard(
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.lg, vertical: OmiSpacing.sm),
          child: Column(
            children: [
              for (final stage in HmSleepStage.values)
                _StageShare(
                  stage: stage,
                  minutes: summary?.minutesIn(stage),
                  total: summary?.stagedMinutes ?? 0,
                  format: hm,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StageShare extends StatelessWidget {
  const _StageShare({required this.stage, required this.minutes, required this.total, required this.format});

  final HmSleepStage stage;
  final int? minutes;
  final int total;
  final String Function(int) format;

  @override
  Widget build(BuildContext context) {
    final color = hmSleepColor(stage);
    final share = minutes == null || total == 0 ? 0.0 : minutes! / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OmiSpacing.sm),
      child: Column(
        children: [
          Row(
            children: [
              HmIconBadge(
                icon: switch (stage) {
                  HmSleepStage.awake => Icons.visibility_rounded,
                  HmSleepStage.rem => Icons.bubble_chart_rounded,
                  HmSleepStage.light => Icons.nights_stay_rounded,
                  HmSleepStage.deep => Icons.bedtime_rounded,
                },
                color: color,
                size: 32,
              ),
              const SizedBox(width: OmiSpacing.sm),
              Expanded(
                  child: Text(hmSleepLabel(stage, chinese: Localizations.localeOf(context).languageCode == 'zh'),
                      style: HmType.body)),
              Text(minutes == null ? '--' : format(minutes!), style: HmType.cardTitle),
              const SizedBox(width: OmiSpacing.xs),
              SizedBox(
                width: 44,
                child: Text(
                  minutes == null ? '' : '${(share * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: HmType.secondary.copyWith(color: color, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: OmiSpacing.xs),
          ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(4)),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 6,
              color: color,
              backgroundColor: color.withValues(alpha: .12),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricDetail extends StatefulWidget {
  const _MetricDetail({
    super.key,
    required this.snapshot,
    required this.spec,
    required this.window,
    required this.controller,
  });

  final Es100HealthSnapshot? snapshot;
  final _MetricSpec spec;
  final ({int start, int end}) window;
  final Es100HealthController controller;

  @override
  State<_MetricDetail> createState() => _MetricDetailState();
}

class _SampleRecordingAction extends StatefulWidget {
  const _SampleRecordingAction({super.key, required this.timestamp, required this.controller, this.compact = false});

  final int timestamp;
  final Es100HealthController controller;
  final bool compact;

  @override
  State<_SampleRecordingAction> createState() => _SampleRecordingActionState();
}

class _SampleRecordingActionState extends State<_SampleRecordingAction> {
  bool _findingRecordings = false;

  Future<void> _openRelatedRecordings() async {
    setState(() => _findingRecordings = true);
    final owner = SharedPreferencesUtil().uid;
    final sampleTime = DateTime.fromMillisecondsSinceEpoch(widget.timestamp * 1000);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    try {
      final ids = await getRecordingIdsAt(sampleTime);
      if (!mounted || SharedPreferencesUtil().uid != owner) return;
      final recordings = <ServerConversation>[];
      for (final id in ids) {
        final result = await getConversationByIdResult(id);
        if (!mounted || SharedPreferencesUtil().uid != owner) return;
        if (!result.ok) throw StateError('Unable to open recording');
        final item = result.item;
        if (item != null && !item.isLocked && !item.isHiddenFromDefaultList) recordings.add(item);
      }
      if (recordings.isEmpty) {
        OmiFeedback.info(context, chinese ? '这个时间没有关联录音' : 'No recording at this time');
        return;
      }
      final recording = recordings.length == 1
          ? recordings.single
          : await showOmiSheet<ServerConversation>(
              context: context,
              builder: (sheetContext) => SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in recordings)
                      HmRow(
                        title: item.structured.title,
                        icon: Icons.graphic_eq_rounded,
                        onTap: () => Navigator.of(sheetContext).pop(item),
                      ),
                  ],
                ),
              ),
            );
      if (!mounted || recording == null || SharedPreferencesUtil().uid != owner) return;
      final origin = recording.startedAt;
      final offset = origin == null ? null : sampleTime.difference(origin).inMilliseconds / 1000;
      await routeToPage(
        context,
        ConversationDetailPage(
          conversation: recording,
          health: widget.controller,
          initialSeekStart: recording.hasAudio() && offset != null && offset >= 0 ? offset : null,
        ),
      );
    } catch (_) {
      if (mounted && SharedPreferencesUtil().uid == owner) OmiFeedback.error(context, context.l10n.failedTryAgain);
    } finally {
      if (mounted) setState(() => _findingRecordings = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: _findingRecordings ? null : _openRelatedRecordings,
        style: TextButton.styleFrom(foregroundColor: HmColors.recordingLink, minimumSize: const Size(44, 44)),
        icon: _findingRecordings
            ? const OmiSpinner(size: OmiSpinnerSize.small)
            : Icon(widget.compact ? Icons.north_east_rounded : Icons.graphic_eq_rounded, size: 16),
        label: Text(widget.compact
            ? _hmText(context, '查找原声', 'Find audio')
            : _hmText(context, '查找此时的录音', 'Find recordings at this time')),
      );
}

class _MetricDetailState extends State<_MetricDetail> {
  int? _selectedTimestamp;

  @override
  Widget build(BuildContext context) {
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final spec = widget.spec;
    final window = widget.window;
    final snapshot = widget.snapshot;
    final samples = (snapshot?.samplesFor(spec.metric) ?? const <Es100HealthSample>[])
        .where((sample) => sample.timestamp >= window.start && sample.timestamp <= window.end)
        .toList();
    final selected = samples.where((sample) => sample.timestamp == _selectedTimestamp).firstOrNull;

    String displaySample(Es100HealthSample sample) => switch (spec.metric) {
          Es100HealthMetric.mood => es100MoodLabel(context, sample.value),
          Es100HealthMetric.bloodPressure => '${sample.value}/${sample.secondary ?? '--'} ${spec.unit}',
          _ => '${sample.value} ${spec.unit}'.trim(),
        };

    void selectAt(double x, double width) {
      if (width <= 0) return;
      final timestamp = window.start + (window.end - window.start) * (x / width).clamp(0, 1);
      final nearest = samples.reduce(
        (left, right) => (left.timestamp - timestamp).abs() <= (right.timestamp - timestamp).abs() ? left : right,
      );
      if (nearest.timestamp != _selectedTimestamp) setState(() => _selectedTimestamp = nearest.timestamp);
    }

    final values = samples.map((sample) => sample.value).toList();
    final mood = spec.metric == Es100HealthMetric.mood;
    String stat(int Function(List<int>) pick) {
      if (values.isEmpty) return '--';
      final value = pick(values);
      return mood ? es100MoodLabel(context, value) : '$value';
    }

    final latest = samples.isEmpty ? null : samples.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.latest, style: HmType.secondary),
              HmValue([_latest(context, snapshot, spec.metric), spec.unit], size: 44, color: spec.color),
              if (latest != null) Text(_clock(context, latest.timestamp), style: HmType.caption),
              const SizedBox(height: OmiSpacing.lg),
              if (spec.metric != Es100HealthMetric.bloodPressure)
                Row(
                  children: [
                    Expanded(
                      child: _Stat(
                        title: chinese ? '平均' : 'Average',
                        value: [
                          if (values.isEmpty)
                            '--'
                          else if (mood)
                            es100MoodLabel(context, (values.reduce((a, b) => a + b) / values.length).round())
                          else
                            '${(values.reduce((a, b) => a + b) / values.length).round()}',
                          mood ? '' : spec.unit,
                        ],
                      ),
                    ),
                    Expanded(
                        child: _Stat(
                            title: chinese ? '最高' : 'High',
                            value: [stat((v) => v.reduce(math.max)), mood ? '' : spec.unit])),
                    Expanded(
                        child: _Stat(
                            title: chinese ? '最低' : 'Low',
                            value: [stat((v) => v.reduce(math.min)), mood ? '' : spec.unit])),
                  ],
                )
              else
                _Stat(title: chinese ? '测量次数' : 'Readings', value: ['${samples.length}', chinese ? '次' : '']),
            ],
          ),
        ),
        HmCard(
          padding: const EdgeInsets.all(OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: OmiSpacing.md),
              if (samples.isEmpty)
                const _EmptyChart(height: 180)
              else
                HmChart(
                  height: 180,
                  painter: HmTrendPainter(
                    samples: samples,
                    color: spec.color,
                    start: window.start,
                    end: window.end,
                    style: spec.style,
                    markers: spec.style == HmTrendStyle.line,
                    gridLines: 4,
                    unit: spec.unit == '%' ? '%' : '',
                  ),
                  labels: const ['00:00', '06:00', '12:00', '18:00', '24:00'],
                  overlay: LayoutBuilder(builder: (context, constraints) {
                    return GestureDetector(
                      excludeFromSemantics: true,
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (event) => selectAt(event.localPosition.dx, constraints.maxWidth),
                      onHorizontalDragStart: (event) => selectAt(event.localPosition.dx, constraints.maxWidth),
                      onHorizontalDragUpdate: (event) => selectAt(event.localPosition.dx, constraints.maxWidth),
                      child: selected == null
                          ? null
                          : Align(
                              alignment: Alignment(
                                ((selected.timestamp - window.start) / (window.end - window.start)) * 2 - 1,
                                0,
                              ),
                              child: ColoredBox(color: spec.color, child: const SizedBox(width: 2, height: 180)),
                            ),
                    );
                  }),
                ),
              if (selected != null)
                Padding(
                  padding: const EdgeInsets.only(top: OmiSpacing.sm),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: _clock(context, selected.timestamp)),
                      const TextSpan(text: ' · '),
                      TextSpan(text: displaySample(selected)),
                    ]),
                    style: HmType.body,
                  ),
                ),
              if (selected != null)
                _SampleRecordingAction(
                  key: ValueKey(selected.timestamp),
                  timestamp: selected.timestamp,
                  controller: widget.controller,
                ),
            ],
          ),
        ),
        if (samples.isNotEmpty) ...[
          HmSectionTitle(chinese ? '记录（${samples.length}）' : 'Readings (${samples.length})'),
          HmGroup(
            children: [
              for (final sample in samples.reversed.take(20))
                HmRow(
                  title: _clock(context, sample.timestamp),
                  value: displaySample(sample),
                  valueColor: HmColors.text,
                  onTap: () => setState(() => _selectedTimestamp = sample.timestamp),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

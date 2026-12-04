import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:omi/pages/es100/health_charts.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Daily goals for the activity rings. The band reports no goals of its own.
const kHmStepGoal = 8000;
const kHmCalorieGoal = 300;
const kHmActiveMinuteGoal = 30;

/// A minute counts as active at brisk-walk cadence or an elevated heart rate. This is an estimate
/// from the band's per-minute samples, not a reading the band reports.
const _activeStepsPerMinute = 60;
const _activeHeartRate = 100;

enum HmHealthPage { sleep, heart, hrv, oxygen, bloodPressure, stress, mood }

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
  return switch (page) {
    HmHealthPage.heart => (
        metric: Es100HealthMetric.heart,
        title: '心率',
        unit: 'BPM',
        icon: Icons.favorite_rounded,
        color: HmColors.heart,
        style: HmTrendStyle.line,
      ),
    HmHealthPage.hrv => (
        metric: Es100HealthMetric.hrv,
        title: '心率变异性',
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

String _moodLabel(BuildContext context, int? value) => switch (value) {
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
    Es100HealthMetric.mood => _moodLabel(context, last.value),
    Es100HealthMetric.bloodPressure => '${last.value}/${last.secondary ?? '--'}',
    _ => '${last.value}',
  };
}

int? _number(String? value) => value == null ? null : double.tryParse(value.split(' ').first)?.round();

/// Minutes of the day with brisk-walk steps or an elevated heart rate.
int _activeMinutes(Es100HealthSnapshot snapshot) {
  final minutes = <int>{
    for (final sample in snapshot.samplesFor(Es100HealthMetric.steps))
      if (sample.value >= _activeStepsPerMinute) sample.timestamp ~/ 60,
    for (final sample in snapshot.samplesFor(Es100HealthMetric.heart))
      if (sample.value >= _activeHeartRate) sample.timestamp ~/ 60,
  };
  return minutes.length;
}

/// Big number with a small unit after it: "6 小时 47 分钟".
class HmValue extends StatelessWidget {
  const HmValue(this.parts, {super.key, this.size = 30, this.color = HmColors.text});

  /// Alternating value / unit; an empty unit is skipped.
  final List<String> parts;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          for (var index = 0; index < parts.length; index++)
            if (parts[index].isNotEmpty)
              TextSpan(
                text: index.isEven ? parts[index] : ' ${parts[index]} ',
                style: index.isEven
                    ? HmType.display.copyWith(fontSize: size, color: color, height: 1.1)
                    : HmType.unit.copyWith(fontSize: size * .42),
              ),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
}

List<String> _duration(int minutes) => ['${minutes ~/ 60}', '小时', (minutes % 60).toString().padLeft(2, '0'), '分钟'];

class _CardTitle extends StatelessWidget {
  const _CardTitle({required this.icon, required this.color, required this.title, this.trailing});

  final IconData icon;
  final Color color;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          HmIconBadge(icon: icon, color: color, size: 30, solid: true),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: HmType.cardTitle)),
          trailing ?? const Icon(Icons.chevron_right_rounded, size: 20, color: HmColors.textTertiary),
        ],
      );
}

/// The Health tab body: activity rings, sleep and heart cards, then a grid of the other readings.
class Es100HealthDashboard extends StatelessWidget {
  const Es100HealthDashboard({
    super.key,
    required this.snapshot,
    required this.day,
    required this.loading,
    required this.onOpen,
  });

  final Es100HealthSnapshot? snapshot;
  final DateTime day;
  final bool loading;
  final ValueChanged<HmHealthPage> onOpen;

  @override
  Widget build(BuildContext context) {
    final window = hmDayWindow(day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActivityCard(snapshot: snapshot),
        const HmSectionTitle('核心数据'),
        _SleepCard(snapshot: snapshot, onTap: () => onOpen(HmHealthPage.sleep)),
        _HeartCard(snapshot: snapshot, window: window, onTap: () => onOpen(HmHealthPage.heart)),
        const HmSectionTitle('更多'),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(16) > 22 ? 1 : 2;
            const gap = OmiSpacing.sm;
            final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              children: [
                for (final page in const [
                  HmHealthPage.hrv,
                  HmHealthPage.oxygen,
                  HmHealthPage.bloodPressure,
                  HmHealthPage.stress,
                  HmHealthPage.mood,
                ])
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

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.snapshot});

  final Es100HealthSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final steps = _number(snapshot?.readings[Es100HealthMetric.steps]?.value);
    final calories = _number(snapshot?.readings[Es100HealthMetric.calories]?.value);
    final active = snapshot == null ? null : _activeMinutes(snapshot!);
    Widget legend(Color color, String title, int? value, int goal, String unit) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Flexible(child: Text(title, style: HmType.secondary.copyWith(fontSize: 13))),
              ]),
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: value == null ? '--' : '$value',
                    style: HmType.display.copyWith(fontSize: 24, height: 1.2),
                  ),
                  TextSpan(text: ' /$goal $unit', style: HmType.caption),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
    return HmCard(
      semanticLabel: '活动',
      padding: const EdgeInsets.all(OmiSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle(
            icon: Icons.directions_run_rounded,
            color: HmColors.steps,
            title: '活动',
            trailing: SizedBox.shrink(),
          ),
          const SizedBox(height: OmiSpacing.md),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ExcludeSemantics(
                    child: CustomPaint(
                      painter: HmRingsPainter([
                        (progress: (steps ?? 0) / kHmStepGoal, color: HmColors.steps),
                        (progress: (calories ?? 0) / kHmCalorieGoal, color: HmColors.calories),
                        (progress: (active ?? 0) / kHmActiveMinuteGoal, color: HmColors.active),
                      ]),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: OmiSpacing.lg),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    legend(HmColors.steps, '步数', steps, kHmStepGoal, '步'),
                    legend(HmColors.calories, l10n.es100TodayCalories, calories, kHmCalorieGoal, '千卡'),
                    legend(HmColors.active, '活动时长（估算）', active, kHmActiveMinuteGoal, '分钟'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SleepCard extends StatelessWidget {
  const _SleepCard({required this.snapshot, required this.onTap});

  final Es100HealthSnapshot? snapshot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final minutes = _number(snapshot?.readings[Es100HealthMetric.sleep]?.value);
    final segments = snapshot?.sleep ?? const <Es100SleepSegment>[];
    final efficiency = _SleepSummary.of(segments)?.efficiency;
    return HmCard(
      onTap: onTap,
      semanticLabel: context.l10n.es100Sleep,
      padding: const EdgeInsets.all(OmiSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(icon: Icons.bedtime_rounded, color: HmColors.sleep, title: context.l10n.es100Sleep),
          const SizedBox(height: OmiSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HmValue(minutes == null ? const ['--', '小时', '--', '分钟'] : _duration(minutes), size: 28),
                    const SizedBox(height: 6),
                    Text(
                      efficiency == null ? '睡眠效率 --' : '睡眠效率 $efficiency%',
                      style: HmType.secondary.copyWith(color: HmColors.sleep, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: OmiSpacing.sm),
              Expanded(
                flex: 6,
                child: segments.isEmpty
                    ? const _EmptyChart(height: 64)
                    : HmChart(
                        height: 64,
                        painter: HmSleepPainter(segments),
                        labels: [_clock(context, segments.first.timestamp), _clock(context, hmSleepEnd(segments))],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeartCard extends StatelessWidget {
  const _HeartCard({required this.snapshot, required this.window, required this.onTap});

  final Es100HealthSnapshot? snapshot;
  final ({int start, int end}) window;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final samples = snapshot?.samplesFor(Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
    return HmCard(
      onTap: onTap,
      semanticLabel: '心率',
      padding: const EdgeInsets.all(OmiSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle(icon: Icons.favorite_rounded, color: HmColors.heart, title: '心率'),
          const SizedBox(height: OmiSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HmValue([samples.isEmpty ? '--' : '${samples.last.value}', 'BPM'], size: 30),
                    const SizedBox(height: 6),
                    Text(samples.isEmpty ? ' ' : _clock(context, samples.last.timestamp), style: HmType.caption),
                  ],
                ),
              ),
              const SizedBox(width: OmiSpacing.sm),
              Expanded(
                flex: 6,
                child: HmChart(
                  height: 56,
                  painter: HmTrendPainter(
                    samples: samples,
                    color: HmColors.heart,
                    start: window.start,
                    end: window.end,
                    gridLines: 2,
                  ),
                  labels: const ['00:00', '12:00', '24:00'],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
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

  int get asleepMinutes => HmSleepStage.values
      .where((stage) => stage != HmSleepStage.awake)
      .fold(0, (sum, stage) => sum + minutesIn(stage));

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
    final spec = _spec(context, page);
    final locale = MaterialLocalizations.of(context);
    return HmLight(
      child: Scaffold(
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
                          HmCircleButton(
                            icon: Icons.arrow_back_ios_new_rounded,
                            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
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
                      if (controller.loading)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: OmiSpacing.lg, vertical: OmiSpacing.xxs),
                          child: LinearProgressIndicator(
                            minHeight: 3,
                            color: HmColors.primary,
                            backgroundColor: HmColors.primarySoft,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
                        child: page == HmHealthPage.sleep
                            ? _SleepDetail(snapshot: snapshot)
                            : _MetricDetail(snapshot: snapshot, spec: spec, window: hmDayWindow(controller.day)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.title, required this.value, this.note, this.noteColor});

  final String title;
  final List<String> value;
  final String? note;
  final Color? noteColor;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: HmType.secondary.copyWith(fontSize: 13)),
          const SizedBox(height: 2),
          HmValue(value, size: 24),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!, style: HmType.caption.copyWith(color: noteColor ?? HmColors.textTertiary)),
          ],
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
    String hm(int minutes) => '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2, '0')}m';
    List<String> hmParts(int? minutes) => minutes == null
        ? const ['--', 'h', '--', 'm']
        : [(minutes ~/ 60).toString().padLeft(2, '0'), 'h', (minutes % 60).toString().padLeft(2, '0'), 'm'];
    final awake = summary?.minutesIn(HmSleepStage.awake);
    final overlays = <(Es100HealthMetric?, String, Color)>[
      (null, '阶段', HmColors.sleep),
      (Es100HealthMetric.heart, '心率', HmColors.heart),
      (Es100HealthMetric.hrv, '心率变异性', HmColors.hrv),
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
              Text('睡眠时长', style: HmType.secondary),
              HmValue(hmParts(summary?.asleepMinutes), size: 44, color: HmColors.sleep),
              const SizedBox(height: OmiSpacing.lg),
              Row(
                children: [
                  Expanded(child: _Stat(title: '卧床时间', value: hmParts(summary?.inBedMinutes))),
                  Expanded(
                    child: _Stat(
                      title: '睡眠效率',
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
                      title: '入睡 – 醒来',
                      value: [
                        summary == null
                            ? '--'
                            : '${_clock(context, summary.start)}–${_clock(context, summary.end)}',
                      ],
                    ),
                  ),
                  Expanded(child: _Stat(title: '清醒', value: hmParts(awake))),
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
              Text('睡眠阶段', style: HmType.cardTitle),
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
                        Text(hmSleepLabel(stage), style: HmType.caption.copyWith(color: HmColors.textSecondary)),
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
                    ChoiceChip(
                      label: Text(label),
                      selected: _overlay == metric,
                      showCheckmark: false,
                      onSelected: summary == null ? null : (_) => setState(() => _overlay = metric),
                      selectedColor: color,
                      backgroundColor: HmColors.track,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _overlay == metric ? Colors.white : HmColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const HmSectionTitle('睡眠比例'),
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
              Expanded(child: Text(hmSleepLabel(stage), style: HmType.body)),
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

class _MetricDetail extends StatelessWidget {
  const _MetricDetail({required this.snapshot, required this.spec, required this.window});

  final Es100HealthSnapshot? snapshot;
  final _MetricSpec spec;
  final ({int start, int end}) window;

  @override
  Widget build(BuildContext context) {
    final samples = snapshot?.samplesFor(spec.metric) ?? const <Es100HealthSample>[];
    final values = samples.map((sample) => sample.value).toList();
    final mood = spec.metric == Es100HealthMetric.mood;
    String stat(int Function(List<int>) pick) {
      if (values.isEmpty) return '--';
      final value = pick(values);
      return mood ? _moodLabel(context, value) : '$value';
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
              Text('最近一次', style: HmType.secondary),
              HmValue([_latest(context, snapshot, spec.metric), spec.unit], size: 44, color: spec.color),
              if (latest != null) Text(_clock(context, latest.timestamp), style: HmType.caption),
              const SizedBox(height: OmiSpacing.lg),
              if (spec.metric != Es100HealthMetric.bloodPressure)
                Row(
                  children: [
                    Expanded(
                      child: _Stat(
                        title: '平均',
                        value: [
                          if (values.isEmpty)
                            '--'
                          else if (mood)
                            _moodLabel(context, (values.reduce((a, b) => a + b) / values.length).round())
                          else
                            '${(values.reduce((a, b) => a + b) / values.length).round()}',
                          mood ? '' : spec.unit,
                        ],
                      ),
                    ),
                    Expanded(child: _Stat(title: '最高', value: [stat((v) => v.reduce(math.max)), mood ? '' : spec.unit])),
                    Expanded(child: _Stat(title: '最低', value: [stat((v) => v.reduce(math.min)), mood ? '' : spec.unit])),
                  ],
                )
              else
                _Stat(title: '测量次数', value: ['${samples.length}', '次']),
            ],
          ),
        ),
        HmCard(
          padding: const EdgeInsets.all(OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('全天趋势', style: HmType.cardTitle),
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
                ),
            ],
          ),
        ),
        if (samples.isNotEmpty) ...[
          HmSectionTitle('记录（${samples.length}）'),
          HmGroup(
            children: [
              for (final sample in samples.reversed.take(20))
                HmRow(
                  title: _clock(context, sample.timestamp),
                  value: switch (spec.metric) {
                    Es100HealthMetric.mood => _moodLabel(context, sample.value),
                    Es100HealthMetric.bloodPressure => '${sample.value}/${sample.secondary ?? '--'} ${spec.unit}',
                    _ => '${sample.value} ${spec.unit}'.trim(),
                  },
                  valueColor: HmColors.text,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

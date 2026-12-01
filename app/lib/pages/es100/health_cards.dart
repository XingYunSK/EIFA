import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/l10n_extensions.dart';

class Es100HealthCards extends StatelessWidget {
  const Es100HealthCards({super.key, required this.snapshot, required this.formatError});

  final Es100HealthSnapshot snapshot;
  final String Function(Exception) formatError;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = MaterialLocalizations.of(context);
    final secondary = OmiType.footnote.copyWith(color: OmiColors.textSecondary);
    final empty = l10n.wrappedNoDataAvailable;

    String timeLabel(TimeOfDay time) => locale.formatTimeOfDay(
          time,
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        );
    String clock(int timestamp) =>
        timeLabel(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(timestamp * 1000)));

    String? errorFor(Es100HealthMetric metric) {
      final error = snapshot.errors[metric];
      return error == null ? null : formatError(error);
    }

    Widget activityValue(Es100HealthMetric metric, String title, IconData icon, Color color) => Expanded(
          child: Column(
            children: [
              ExcludeSemantics(child: Icon(icon, size: OmiSpacing.lg, color: color)),
              const SizedBox(height: OmiSpacing.xxs),
              Text(title, style: secondary, textAlign: TextAlign.center),
              Text(
                snapshot.readings[metric]?.value ?? errorFor(metric) ?? empty,
                textAlign: TextAlign.center,
                style: OmiType.headline,
              ),
            ],
          ),
        );

    Widget metricCard(Es100HealthMetric metric, String title, Color color, _TrendStyle style) {
      final reading = snapshot.readings[metric];
      final timestamp = reading?.timestamp;
      final samples = snapshot.samplesFor(metric);
      final date = timestamp == null ? null : DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
      final value = metric == Es100HealthMetric.mood
          ? switch (samples.lastOrNull?.value) {
              1 => l10n.es100MoodLow,
              2 => l10n.es100MoodNeutral,
              3 => l10n.es100MoodPositive,
              _ => null,
            }
          : reading?.value;
      return _HealthCard(
        title: title,
        subtitle: date == null ? null : '${locale.formatShortDate(date)} · ${clock(timestamp!)}',
        child: value == null
            ? Text(errorFor(metric) ?? empty, style: secondary)
            : _ReadingChart(
                value: value,
                color: color,
                chart: _Chart(painter: _TrendPainter(samples, color, style)),
              ),
      );
    }

    final steps = snapshot.samplesFor(Es100HealthMetric.steps);
    final sleep = snapshot.sleep;
    final sleepReading = snapshot.readings[Es100HealthMetric.sleep];
    final sleepDay = sleepReading?.timestamp;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HealthCard(
          child: Column(
            children: [
              if (steps.isNotEmpty) ...[
                Text(timeLabel(const TimeOfDay(hour: 0, minute: 0)), style: secondary),
                _Chart(height: 130, painter: _ActivityPainter(steps, OmiColors.success, OmiColors.border)),
                Text(timeLabel(const TimeOfDay(hour: 12, minute: 0)), style: secondary),
                const SizedBox(height: OmiSpacing.md),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  activityValue(
                    Es100HealthMetric.steps,
                    l10n.es100TodaySampledSteps,
                    Icons.directions_walk_rounded,
                    OmiColors.success,
                  ),
                  activityValue(
                    Es100HealthMetric.calories,
                    l10n.es100TodayCalories,
                    Icons.local_fire_department_outlined,
                    OmiColors.danger,
                  ),
                ],
              ),
            ],
          ),
        ),
        _HealthCard(
          title: l10n.es100Sleep,
          subtitle:
              sleepDay == null ? null : locale.formatShortDate(DateTime.fromMillisecondsSinceEpoch(sleepDay * 1000)),
          child: sleepReading == null || sleep.isEmpty
              ? Text(errorFor(Es100HealthMetric.sleep) ?? empty, style: secondary)
              : _ReadingChart(
                  value: '${sleepReading.value} ${l10n.minutes}',
                  color: Colors.deepPurpleAccent,
                  chart: Column(
                    children: [
                      _Chart(height: 48, painter: _SleepPainter(sleep)),
                      Text(
                        '${clock(sleep.first.timestamp)} – ${clock(_sleepEnd(sleep))}',
                        style: secondary,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
        ),
        metricCard(Es100HealthMetric.heart, l10n.es100LatestHeartRate, OmiColors.danger, _TrendStyle.area),
        metricCard(Es100HealthMetric.bloodPressure, l10n.es100BloodPressure, OmiColors.warning, _TrendStyle.range),
        metricCard(Es100HealthMetric.oxygen, l10n.es100BloodOxygen, Colors.teal, _TrendStyle.area),
        metricCard(Es100HealthMetric.stress, l10n.es100Stress, Colors.blue, _TrendStyle.bars),
        metricCard(Es100HealthMetric.mood, l10n.es100Mood, Colors.lightBlue, _TrendStyle.bars),
        metricCard(Es100HealthMetric.hrv, 'HRV', OmiColors.success, _TrendStyle.area),
      ],
    );
  }
}

class _HealthCard extends StatelessWidget {
  const _HealthCard({this.title, this.subtitle, required this.child});

  final String? title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: OmiSpacing.sm),
        padding: const EdgeInsets.all(OmiSpacing.md),
        decoration: BoxDecoration(
          color: OmiColors.surface1,
          borderRadius: OmiRadius.lgAll,
          border: Border.all(color: OmiColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final text?) ...[
              Text(text, style: OmiType.headline),
              if (subtitle case final detail?)
                Text(detail, style: OmiType.footnote.copyWith(color: OmiColors.textSecondary)),
              const SizedBox(height: OmiSpacing.xs),
            ],
            child,
          ],
        ),
      );
}

class _ReadingChart extends StatelessWidget {
  const _ReadingChart({required this.value, required this.color, required this.chart});

  final String value;
  final Color color;
  final Widget chart;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      value,
      style: OmiType.title2.copyWith(color: Color.lerp(OmiColors.textPrimary, color, .55)),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 250 || MediaQuery.textScalerOf(context).scale(16) > 20
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [label, chart])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: label),
                const SizedBox(width: OmiSpacing.sm),
                Expanded(child: chart),
              ],
            ),
    );
  }
}

class _Chart extends StatelessWidget {
  const _Chart({required this.painter, this.height = 54});

  final CustomPainter painter;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: height,
        child: CustomPaint(painter: painter),
      );
}

class _ActivityPainter extends CustomPainter {
  _ActivityPainter(this.samples, this.color, this.track);

  final List<Es100HealthSample> samples;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final hours = <int>{};
    for (final sample in samples) {
      hours.add(DateTime.fromMillisecondsSinceEpoch(sample.timestamp * 1000).hour);
    }
    const section = 2 * math.pi / 24;
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide * .43);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    for (var hour = 0; hour < 24; hour++) {
      brush.color = hours.contains(hour) ? color : track;
      canvas.drawArc(ring, -math.pi / 2 + (hour + .5) * section - .025, .05, false, brush);
    }
  }

  @override
  bool shouldRepaint(_ActivityPainter oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.color != color || oldDelegate.track != track;
}

enum _TrendStyle { area, range, bars }

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.samples, this.color, this.style);

  final List<Es100HealthSample> samples;
  final Color color;
  final _TrendStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty || size.width <= 8) return;
    const inset = 4.0;
    final first = samples.first.timestamp;
    final span = samples.last.timestamp - first;
    final values = samples.expand((sample) => [sample.value, if (sample.secondary case final value?) value]);
    final low = style == _TrendStyle.bars ? 0 : values.reduce(math.min);
    final high = values.reduce(math.max);
    final bottom = size.height - inset;
    double x(Es100HealthSample s) =>
        span == 0 ? size.width / 2 : inset + (size.width - 2 * inset) * (s.timestamp - first) / span;
    double y(int value) => high == low ? size.height / 2 : bottom - (bottom - inset) * (value - low) / (high - low);
    final brush = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.5;

    if (style != _TrendStyle.area) {
      for (final sample in samples) {
        final px = x(sample);
        final end = style == _TrendStyle.range ? y(sample.secondary ?? sample.value) : bottom;
        canvas.drawLine(Offset(px, y(sample.value)), Offset(px, end), brush);
        if (style == _TrendStyle.range) {
          canvas.drawCircle(Offset(px, y(sample.value)), 2.5, brush);
          canvas.drawCircle(Offset(px, end), 2.5, brush);
        }
      }
      return;
    }

    final shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [color.withValues(alpha: .36), color.withValues(alpha: 0)],
    ).createShader(Offset.zero & size);
    void drawSegment(List<Es100HealthSample> segment) {
      final start = segment.first;
      if (segment.length == 1) {
        canvas.drawCircle(Offset(x(start), y(start.value)), 3, brush);
        return;
      }
      final line = Path()..moveTo(x(start), y(start.value));
      for (final sample in segment.skip(1)) {
        line.lineTo(x(sample), y(sample.value));
      }
      final fill = Path.from(line)
        ..lineTo(x(segment.last), bottom)
        ..lineTo(x(start), bottom)
        ..close();
      canvas.drawPath(fill, Paint()..shader = shader);
      canvas.drawPath(line, brush..style = PaintingStyle.stroke);
      brush.style = PaintingStyle.fill;
    }

    // Keep gaps between widely separated samples visible.
    const gap = 15 * 60;
    var start = 0;
    for (var index = 1; index < samples.length; index++) {
      if (samples[index].timestamp - samples[index - 1].timestamp > gap) {
        drawSegment(samples.sublist(start, index));
        start = index;
      }
    }
    drawSegment(samples.sublist(start));
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.color != color || oldDelegate.style != style;
}

int _sleepEnd(List<Es100SleepSegment> segments) =>
    segments.map((segment) => segment.timestamp + segment.minutes * Duration.secondsPerMinute).reduce(math.max);

class _SleepPainter extends CustomPainter {
  _SleepPainter(this.segments);

  final List<Es100SleepSegment> segments;

  @override
  void paint(Canvas canvas, Size size) {
    final first = segments.first.timestamp;
    final span = _sleepEnd(segments) - first;
    final lane = size.height / 4;
    for (final segment in segments) {
      final (level, color) = switch (segment.stage) {
        1 => (3, Colors.deepPurpleAccent),
        2 => (2, Colors.purpleAccent),
        3 => (0, Colors.orangeAccent),
        4 => (1, Colors.indigoAccent),
        _ => (2, Colors.blueGrey),
      };
      final x = size.width * (segment.timestamp - first) / span;
      final width = size.width * segment.minutes * Duration.secondsPerMinute / span;
      final rect = Rect.fromLTWH(x, level * lane, width, lane - 2);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_SleepPainter oldDelegate) => oldDelegate.segments != segments;
}

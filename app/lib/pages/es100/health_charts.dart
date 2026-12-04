import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';

int hmSeconds(DateTime date) => date.millisecondsSinceEpoch ~/ 1000;

/// Local midnight to the next local midnight of [day], in epoch seconds.
({int start, int end}) hmDayWindow(DateTime day) => (
      start: hmSeconds(DateTime(day.year, day.month, day.day)),
      end: hmSeconds(DateTime(day.year, day.month, day.day + 1)),
    );

// ---------------------------------------------------------------------------------------------
// Activity rings

typedef HmRing = ({double progress, Color color});

/// Concentric goal rings, outermost first.
class HmRingsPainter extends CustomPainter {
  HmRingsPainter(this.rings);

  final List<HmRing> rings;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = size.shortestSide * .1;
    var radius = size.shortestSide / 2 - stroke / 2;
    for (final ring in rings) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = ring.color.withValues(alpha: .15),
      );
      final progress = ring.progress.isNaN ? 0.0 : ring.progress.clamp(0.0, 1.0);
      if (progress > 0) {
        canvas.drawArc(
          rect,
          -math.pi / 2,
          2 * math.pi * math.max(progress, .015),
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeCap = StrokeCap.round
            ..color = ring.color,
        );
      }
      radius -= stroke * 1.3;
    }
  }

  @override
  bool shouldRepaint(HmRingsPainter oldDelegate) => oldDelegate.rings != rings;
}

// ---------------------------------------------------------------------------------------------
// Sleep stages

enum HmSleepStage { awake, rem, light, deep }

/// The vendor SDK's sleep types: 1 deep, 2 light, 3 awake, 4 REM; anything else reads as light.
HmSleepStage hmSleepStage(int stage) => switch (stage) {
      1 => HmSleepStage.deep,
      3 => HmSleepStage.awake,
      4 => HmSleepStage.rem,
      _ => HmSleepStage.light,
    };

Color hmSleepColor(HmSleepStage stage) => switch (stage) {
      HmSleepStage.awake => HmColors.sleepAwake,
      HmSleepStage.rem => HmColors.sleepRem,
      HmSleepStage.light => HmColors.sleepLight,
      HmSleepStage.deep => HmColors.sleepDeep,
    };

String hmSleepLabel(HmSleepStage stage) => switch (stage) {
      HmSleepStage.awake => '清醒',
      HmSleepStage.rem => '快速眼动',
      HmSleepStage.light => '浅睡眠',
      HmSleepStage.deep => '深睡眠',
    };

int hmSleepEnd(List<Es100SleepSegment> segments) =>
    segments.map((segment) => segment.timestamp + segment.minutes * Duration.secondsPerMinute).reduce(math.max);

/// A hypnogram: awake on the top lane, deep on the bottom.
class HmSleepPainter extends CustomPainter {
  HmSleepPainter(this.segments, {this.dimmed = false});

  final List<Es100SleepSegment> segments;
  final bool dimmed;

  @override
  void paint(Canvas canvas, Size size) {
    if (segments.isEmpty) return;
    final first = segments.first.timestamp;
    final span = math.max(1, hmSleepEnd(segments) - first);
    final lane = size.height / HmSleepStage.values.length;
    canvas.drawLine(
      Offset(0, size.height - .5),
      Offset(size.width, size.height - .5),
      Paint()
        ..color = HmColors.divider
        ..strokeWidth = 1,
    );
    for (final segment in segments) {
      final stage = hmSleepStage(segment.stage);
      final x = size.width * (segment.timestamp - first) / span;
      final width = math.max(2.0, size.width * segment.minutes * Duration.secondsPerMinute / span);
      final rect = Rect.fromLTWH(x, stage.index * lane + lane * .14, width, lane * .72);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(math.min(4, lane * .2))),
        Paint()..color = hmSleepColor(stage).withValues(alpha: dimmed ? .22 : 1),
      );
    }
  }

  @override
  bool shouldRepaint(HmSleepPainter oldDelegate) => oldDelegate.segments != segments || oldDelegate.dimmed != dimmed;
}

// ---------------------------------------------------------------------------------------------
// Trends

enum HmTrendStyle { line, bars, range }

/// Samples placed on a fixed time window ([start]–[end], epoch seconds) so charts of the same day
/// line up. With [markers], the line shows its average, highest and lowest readings.
class HmTrendPainter extends CustomPainter {
  HmTrendPainter({
    required this.samples,
    required this.color,
    required this.start,
    required this.end,
    this.style = HmTrendStyle.line,
    this.markers = false,
    this.gridLines = 0,
    this.unit = '',
  });

  final List<Es100HealthSample> samples;
  final Color color;
  final int start;
  final int end;
  final HmTrendStyle style;
  final bool markers;
  final int gridLines;
  final String unit;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = HmColors.divider
      ..strokeWidth = 1;
    for (var index = 1; index < gridLines; index++) {
      final x = size.width * index / gridLines;
      _dashedLine(canvas, Offset(x, 0), Offset(x, size.height), grid, vertical: true);
    }
    canvas.drawLine(Offset(0, size.height - .5), Offset(size.width, size.height - .5), grid);

    final visible = samples.where((sample) => sample.timestamp >= start && sample.timestamp <= end).toList();
    if (visible.isEmpty || size.width <= 8 || end <= start) return;
    const top = 6.0;
    final bottom = size.height - 2;
    final values = visible.expand((sample) => [sample.value, if (sample.secondary case final value?) value]);
    var low = style == HmTrendStyle.bars ? 0 : values.reduce(math.min);
    var high = values.reduce(math.max);
    if (style != HmTrendStyle.bars) {
      final pad = math.max(2, ((high - low) * .15).round());
      low -= pad;
      high += pad;
    }
    double x(int timestamp) => size.width * (timestamp - start) / (end - start);
    double y(int value) => high == low ? (top + bottom) / 2 : bottom - (bottom - top) * (value - low) / (high - low);

    final brush = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2;

    switch (style) {
      case HmTrendStyle.bars:
        final width = math.max(2.0, size.width / 120);
        for (final sample in visible) {
          final px = x(sample.timestamp);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTRB(px - width / 2, y(sample.value), px + width / 2, bottom),
              Radius.circular(width / 2),
            ),
            Paint()..color = color,
          );
        }
      case HmTrendStyle.range:
        for (final sample in visible) {
          final px = x(sample.timestamp);
          final other = y(sample.secondary ?? sample.value);
          canvas.drawLine(Offset(px, y(sample.value)), Offset(px, other), brush..strokeWidth = 3);
          canvas.drawCircle(Offset(px, y(sample.value)), 2.5, brush);
          canvas.drawCircle(Offset(px, other), 2.5, brush);
        }
      case HmTrendStyle.line:
        final shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .28), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size);
        void segment(List<Es100HealthSample> run) {
          final first = run.first;
          if (run.length == 1) {
            canvas.drawCircle(Offset(x(first.timestamp), y(first.value)), 2.5, Paint()..color = color);
            return;
          }
          final line = Path()..moveTo(x(first.timestamp), y(first.value));
          for (final sample in run.skip(1)) {
            line.lineTo(x(sample.timestamp), y(sample.value));
          }
          final fill = Path.from(line)
            ..lineTo(x(run.last.timestamp), bottom)
            ..lineTo(x(first.timestamp), bottom)
            ..close();
          canvas.drawPath(fill, Paint()..shader = shader);
          canvas.drawPath(line, Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
        }

        // Gaps of more than 15 minutes stay visible as breaks in the line.
        const gap = 15 * 60;
        var from = 0;
        for (var index = 1; index < visible.length; index++) {
          if (visible[index].timestamp - visible[index - 1].timestamp > gap) {
            segment(visible.sublist(from, index));
            from = index;
          }
        }
        segment(visible.sublist(from));
    }

    if (!markers || style == HmTrendStyle.range) return;
    final average = (visible.fold<int>(0, (sum, sample) => sum + sample.value) / visible.length).round();
    final highest = visible.reduce((a, b) => b.value > a.value ? b : a);
    final lowest = visible.reduce((a, b) => b.value < a.value ? b : a);
    final averageY = y(average);
    _dashedLine(
      canvas,
      Offset(0, averageY),
      Offset(size.width, averageY),
      Paint()
        ..color = color.withValues(alpha: .7)
        ..strokeWidth = 1,
    );
    _label(canvas, size, '平均 $average$unit', Offset(size.width, averageY), alignEnd: true, above: true);
    for (final (sample, title, above) in [(highest, '最高', true), (lowest, '最低', false)]) {
      // A flat line has one extreme; label it once.
      if (!above && highest.timestamp == lowest.timestamp) break;
      final point = Offset(x(sample.timestamp), y(sample.value));
      canvas.drawCircle(point, 4, Paint()..color = Colors.white);
      canvas.drawCircle(point, 3, Paint()..color = color);
      _label(canvas, size, '$title ${sample.value}$unit', point, above: above);
    }
  }

  void _label(Canvas canvas, Size size, String text, Offset at, {bool alignEnd = false, bool above = true}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignEnd
        ? size.width - painter.width
        : (at.dx - painter.width / 2).clamp(0.0, math.max(0.0, size.width - painter.width)).toDouble();
    final dy = (above ? at.dy - painter.height - 4 : at.dy + 4)
        .clamp(0.0, math.max(0.0, size.height - painter.height))
        .toDouble();
    painter.paint(canvas, Offset(dx, dy));
  }

  void _dashedLine(Canvas canvas, Offset from, Offset to, Paint paint, {bool vertical = false}) {
    const dash = 4.0;
    const space = 4.0;
    final length = (to - from).distance;
    final direction = (to - from) / length;
    for (var travelled = 0.0; travelled < length; travelled += dash + space) {
      final a = from + direction * travelled;
      final b = from + direction * math.min(length, travelled + dash);
      canvas.drawLine(a, b, paint);
    }
  }

  @override
  bool shouldRepaint(HmTrendPainter oldDelegate) =>
      oldDelegate.samples != samples ||
      oldDelegate.color != color ||
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.style != style ||
      oldDelegate.markers != markers;
}

/// A chart with time labels under it.
class HmChart extends StatelessWidget {
  const HmChart({super.key, required this.painter, required this.labels, this.height = 64});

  final CustomPainter painter;
  final List<String> labels;
  final double height;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: SizedBox(height: height, child: CustomPaint(painter: painter))),
          if (labels.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: labels.length == 1 ? MainAxisAlignment.center : MainAxisAlignment.spaceBetween,
              children: [for (final label in labels) Text(label, style: HmType.caption)],
            ),
          ],
        ],
      );
}

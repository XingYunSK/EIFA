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
  HmRingsPainter(this.rings, {this.highlightedIndex});

  final List<HmRing> rings;
  final int? highlightedIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = size.shortestSide * .1;
    var radius = size.shortestSide / 2 - stroke / 2;
    for (final (index, ring) in rings.indexed) {
      final emphasis = highlightedIndex == null || highlightedIndex == index ? 1.0 : .35;
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = ring.color.withValues(alpha: .22 * emphasis),
      );
      final progress = ring.progress.isNaN ? 0.0 : ring.progress.clamp(0.0, 1.0).toDouble();
      if (progress > 0) {
        canvas.drawArc(
          rect,
          -math.pi / 2,
          2 * math.pi * math.max(progress, .015).toDouble(),
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeCap = StrokeCap.round
            ..color = ring.color.withValues(alpha: emphasis),
        );
      }
      radius -= stroke * 1.3;
    }
  }

  @override
  bool shouldRepaint(HmRingsPainter oldDelegate) =>
      oldDelegate.rings != rings || oldDelegate.highlightedIndex != highlightedIndex;
}

class HmOpenGaugePainter extends CustomPainter {
  const HmOpenGaugePainter({required this.progress, required this.color, required this.trackColor});

  final double? progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const start = 5 * math.pi / 6;
    const sweep = 4 * math.pi / 3;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - 4);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = trackColor;
    canvas.drawArc(rect, start, sweep, false, paint);
    final fraction = progress?.clamp(0.0, 1.0).toDouble() ?? 0.0;
    if (fraction > 0) canvas.drawArc(rect, start, sweep * fraction, false, paint..color = color);
  }

  @override
  bool shouldRepaint(HmOpenGaugePainter oldDelegate) =>
      progress != oldDelegate.progress || color != oldDelegate.color || trackColor != oldDelegate.trackColor;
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

String hmSleepLabel(HmSleepStage stage, {required bool chinese}) => switch (stage) {
      HmSleepStage.awake => chinese ? '清醒' : 'Awake',
      HmSleepStage.rem => chinese ? '快速眼动' : 'REM',
      HmSleepStage.light => chinese ? '浅睡眠' : 'Light sleep',
      HmSleepStage.deep => chinese ? '深睡眠' : 'Deep sleep',
    };

int hmSleepEnd(List<Es100SleepSegment> segments) => segments
    .map((segment) => segment.timestamp + segment.minutes * Duration.secondsPerMinute)
    .reduce((latest, candidate) => latest > candidate ? latest : candidate);

int? hmSleepEfficiency(List<Es100SleepSegment> segments) {
  if (segments.isEmpty) return null;
  var end = segments.first.timestamp;
  var asleep = 0;
  for (final segment in segments) {
    if (segment.timestamp != end) return null;
    end += segment.minutes * Duration.secondsPerMinute;
    if (hmSleepStage(segment.stage) != HmSleepStage.awake) asleep += segment.minutes;
  }
  final minutes = (end - segments.first.timestamp) / Duration.secondsPerMinute;
  return minutes == 0 ? null : (asleep * 100 / minutes).round();
}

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
    this.showMidline = false,
    this.unit = '',
    this.gapSeconds = 15 * 60,
    this.drawBaseline = true,
    this.showPeakDot = false,
    this.fillArea = true,
    this.lineGradient,
  });

  final List<Es100HealthSample> samples;
  final Color color;
  final int start;
  final int end;
  final HmTrendStyle style;
  final bool markers;
  final int gridLines;
  final bool showMidline;
  final String unit;
  final int gapSeconds;
  final bool drawBaseline;
  final bool showPeakDot;
  final bool fillArea;
  final LinearGradient? lineGradient;

  late final _visible = samples.where((sample) => sample.timestamp >= start && sample.timestamp <= end).toList();

  late final _bounds = () {
    final values = _visible.expand((sample) => [sample.value, if (sample.secondary case final value?) value]);
    final low = style == HmTrendStyle.bars ? 0 : values.reduce(math.min);
    final high = values.reduce(math.max);
    final pad = style == HmTrendStyle.bars ? 0 : math.max(2, ((high - low) * .15).round());
    return (low: low - pad, high: high + pad);
  }();

  double _x(int timestamp, Size size) => size.width * (timestamp - start) / (end - start);

  double _y(int value, Size size) {
    const top = 6.0;
    final bottom = size.height - 2;
    final (low: low, high: high) = _bounds;
    return high == low ? (top + bottom) / 2 : bottom - (bottom - top) * (value - low) / (high - low);
  }

  Offset pointFor(Es100HealthSample sample, Size size) => Offset(_x(sample.timestamp, size), _y(sample.value, size));

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = HmColors.divider
      ..strokeWidth = 1;
    for (var index = 1; index < gridLines; index++) {
      final x = size.width * index / gridLines;
      _dashedLine(canvas, Offset(x, 0), Offset(x, size.height), grid, vertical: true);
    }
    if (showMidline && size.width > 0) {
      _dashedLine(canvas, Offset(0, size.height / 2), Offset(size.width, size.height / 2), grid);
    }
    if (drawBaseline) canvas.drawLine(Offset(0, size.height - .5), Offset(size.width, size.height - .5), grid);

    final visible = _visible;
    if (visible.isEmpty || size.width <= 8 || end <= start) return;
    final bottom = size.height - 2;
    double x(int timestamp) => _x(timestamp, size);
    double y(int value) => _y(value, size);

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
        final bounds = Offset.zero & size;
        final lineShader = lineGradient?.createShader(bounds);
        final topColor = lineGradient?.colors.first ?? color;
        final shader = fillArea
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [topColor.withValues(alpha: .28), color.withValues(alpha: .12), color.withValues(alpha: 0)],
                stops: const [0, .55, 1],
              ).createShader(bounds)
            : null;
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
          if (shader != null) {
            final fill = Path.from(line)
              ..lineTo(x(run.last.timestamp), bottom)
              ..lineTo(x(first.timestamp), bottom)
              ..close();
            canvas.drawPath(fill, Paint()..shader = shader);
          }
          canvas.drawPath(
              line,
              Paint()
                ..color = color
                ..shader = lineShader
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2
                ..strokeJoin = StrokeJoin.round
                ..strokeCap = StrokeCap.round);
        }

        // Gaps of more than 15 minutes stay visible as breaks in the line.
        var from = 0;
        for (var index = 1; index < visible.length; index++) {
          if (visible[index].timestamp - visible[index - 1].timestamp > gapSeconds) {
            segment(visible.sublist(from, index));
            from = index;
          }
        }
        segment(visible.sublist(from));
    }

    if (showPeakDot && style == HmTrendStyle.line) {
      final peak = visible.reduce((a, b) => a.value >= b.value ? a : b);
      final point = Offset(x(peak.timestamp), y(peak.value));
      canvas.drawCircle(point, 5, Paint()..color = HmColors.card);
      canvas.drawCircle(point, 3, Paint()..color = color);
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
        style: HmType.caption.copyWith(fontWeight: FontWeight.w600, color: HmColors.textSecondary),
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
      oldDelegate.gapSeconds != gapSeconds ||
      oldDelegate.showMidline != showMidline ||
      oldDelegate.drawBaseline != drawBaseline ||
      oldDelegate.showPeakDot != showPeakDot ||
      oldDelegate.fillArea != fillArea ||
      oldDelegate.lineGradient != lineGradient ||
      oldDelegate.style != style ||
      oldDelegate.markers != markers;
}

/// A chart with time labels under it.
class HmChart extends StatelessWidget {
  const HmChart({super.key, required this.painter, required this.labels, this.height = 64, this.overlay});

  final CustomPainter painter;
  final List<String> labels;
  final double height;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(child: CustomPaint(painter: painter)),
                if (overlay case final content?) content,
              ],
            ),
          ),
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

/// Maps a chart gesture to a fraction along its time axis.
class HmChartScrubber extends StatelessWidget {
  const HmChartScrubber({super.key, required this.onSelect, this.marker, required this.color});

  final ValueChanged<double> onSelect;
  final double? marker;
  final Color color;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
        void select(double x) {
          if (constraints.maxWidth > 0) onSelect((x / constraints.maxWidth).clamp(0.0, 1.0));
        }

        final position = marker;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: (event) => select(event.localPosition.dx),
          onHorizontalDragStart: (event) => select(event.localPosition.dx),
          onHorizontalDragUpdate: (event) => select(event.localPosition.dx),
          child: position == null
              ? null
              : Align(
                  alignment: Alignment(position.clamp(0.0, 1.0) * 2 - 1, 0),
                  child: SizedBox(width: 2, height: double.infinity, child: ColoredBox(color: color)),
                ),
        );
      });
}

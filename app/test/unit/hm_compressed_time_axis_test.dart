import 'package:flutter_test/flutter_test.dart';
import 'package:omi/pages/es100/health_charts.dart';

void main() {
  group('HmCompressedTimeAxis', () {
    const start = 0; // 00:00
    const end = 17 * 3600 + 38 * 60; // 17:38

    test('stays linear when no gap exceeds threshold', () {
      final axis = HmCompressedTimeAxis.fromTimestamps(
        start: start,
        end: end,
        timestamps: [
          for (var m = 0; m <= 17 * 60 + 38; m += 30) m * 60,
        ],
      );

      expect(axis.start, start);
      expect(axis.end, end);
      expect(axis.collapsedGaps, isEmpty);
      expect(axis.fractionOf(start), 0.0);
      expect(axis.fractionOf(end), 1.0);
      expect(axis.fractionOf(end ~/ 2), closeTo(0.5, 1e-6));
      expect(axis.isInCollapsedGap(0.5), isFalse);
      expect(axis.timestampAt(0.5), closeTo(end / 2, 1));
    });

    test('compresses a 12-hour interior empty gap while keeping active segments readable', () {
      const morningEnd = 45 * 60; // 00:45
      const afternoonStart = 13 * 3600 + 38 * 60; // 13:38
      final timestamps = [
        for (var m = 0; m <= 45; m += 5) m * 60,
        for (var m = 13 * 60 + 38; m <= 17 * 60 + 38; m += 5) m * 60,
      ];

      final axis = HmCompressedTimeAxis.fromTimestamps(
        start: start,
        end: end,
        timestamps: timestamps,
      );

      expect(axis.start, start);
      expect(axis.end, end);
      expect(axis.collapsedGaps, hasLength(1));
      final gap = axis.collapsedGaps.single;
      expect(gap.start, morningEnd);
      expect(gap.end, afternoonStart);
      expect(gap.endFraction - gap.startFraction, closeTo(0.08, 1e-6));

      final afternoonFraction = 1.0 - axis.fractionOf(afternoonStart);
      expect(afternoonFraction, greaterThan(0.70));

      var prev = -1.0;
      for (final t in timestamps) {
        final f = axis.fractionOf(t);
        expect(f, greaterThan(prev));
        prev = f;
        expect(axis.timestampAt(f), closeTo(t, 1));
        expect(axis.isInCollapsedGap(f), isFalse);
      }

      final gapMid = (gap.startFraction + gap.endFraction) / 2;
      expect(axis.isInCollapsedGap(gapMid), isTrue);
    });

    test('trims long leading and trailing empty edges', () {
      final leading = HmCompressedTimeAxis.fromTimestamps(
        start: 0,
        end: 17 * 3600,
        timestamps: [11 * 3600, 12 * 3600, 16 * 3600],
      );
      expect(leading.start, 11 * 3600 - 10 * 60);
      expect(leading.end, 17 * 3600);
      expect(leading.collapsedGaps, hasLength(1));

      final trailing = HmCompressedTimeAxis.fromTimestamps(
        start: 0,
        end: 17 * 3600,
        timestamps: [10 * 60, 30 * 60, 60 * 60],
      );
      expect(trailing.start, 0);
      expect(trailing.end, 60 * 60 + 10 * 60);
      expect(trailing.collapsedGaps, isEmpty);
    });

    test('caps total collapsed fraction across many gaps and handles single-point segments', () {
      final timestamps = [
        10 * 60,
        4 * 3600,
        8 * 3600,
        12 * 3600,
        16 * 3600,
      ];
      final axis = HmCompressedTimeAxis.fromTimestamps(
        start: 0,
        end: 16 * 3600 + 20 * 60,
        timestamps: timestamps,
      );

      expect(axis.collapsedGaps, hasLength(4));
      final totalGap = axis.collapsedGaps.fold<double>(
        0.0,
        (sum, gap) => sum + (gap.endFraction - gap.startFraction),
      );
      expect(totalGap, closeTo(0.24, 1e-6));

      var prev = -1.0;
      for (final t in timestamps) {
        final f = axis.fractionOf(t);
        expect(f.isFinite, isTrue);
        expect(f, greaterThanOrEqualTo(0.0));
        expect(f, lessThanOrEqualTo(1.0));
        expect(f, greaterThan(prev));
        prev = f;
      }
    });

    test('handles empty timestamps safely', () {
      final axis = HmCompressedTimeAxis.fromTimestamps(
        start: start,
        end: end,
        timestamps: const [],
      );
      expect(axis.collapsedGaps, isEmpty);
      expect(axis.fractionOf(start), 0.0);
      expect(axis.fractionOf(end), 1.0);
    });
  });
}

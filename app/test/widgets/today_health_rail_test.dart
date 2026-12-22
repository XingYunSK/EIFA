import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_health.dart';
import 'package:omi/services/es100/health.dart';

class _FakeSnapshot extends Es100HealthSnapshot {
  _FakeSnapshot(this._heartSamples) {
    readings[Es100HealthMetric.heart] = (value: '${_heartSamples.last.value}', timestamp: _heartSamples.last.timestamp);
  }

  final List<Es100HealthSample> _heartSamples;

  @override
  List<Es100HealthSample> samplesFor(Es100HealthMetric metric) =>
      metric == Es100HealthMetric.heart ? _heartSamples : const [];
}

class _FakeHealthController extends Es100HealthController {
  _FakeHealthController(this._records);

  final Map<DateTime, ({DateTime readAt, Es100HealthSnapshot data})> _records;

  @override
  bool get connected => true;

  @override
  ({DateTime readAt, Es100HealthSnapshot data})? recordFor(DateTime day) => _records[DateUtils.dateOnly(day)];
}

void main() {
  testWidgets('TodayHealthOverview renders dual-track recording rail without scatter dots', (tester) async {
    final day = DateTime(2026, 12, 22);
    final t1 = DateTime(2026, 12, 22, 10, 0, 0);
    final t2 = DateTime(2026, 12, 22, 10, 0, 10);
    final t3 = DateTime(2026, 12, 22, 15, 0);
    final heart = <Es100HealthSample>[
      (timestamp: t1.millisecondsSinceEpoch ~/ 1000, value: 78, secondary: null),
      (timestamp: t3.millisecondsSinceEpoch ~/ 1000, value: 85, secondary: null),
    ];
    final health = _FakeHealthController({
      DateUtils.dateOnly(day): (readAt: t3, data: _FakeSnapshot(heart)),
    });
    addTearDown(health.dispose);

    ServerConversation makeConv(String id, DateTime at) => ServerConversation(
          id: id,
          createdAt: at,
          startedAt: at,
          finishedAt: at.add(const Duration(minutes: 5)),
          structured: Structured('Conv $id', ''),
        );

    final conversations = [
      makeConv('c1', t1),
      makeConv('c2', t2),
      makeConv('c3', t3),
    ];

    String? focused;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: TodayHealthOverview(
            health: health,
            day: day,
            conversations: conversations,
            onFocusRecording: (id) => focused = id,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Expand the heart trend card.
    await tester.tap(find.byKey(const ValueKey('today_health_trend')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today_health_recording_rail')), findsOneWidget);
    // Cluster badge '2' for the two nearby recordings (c1, c2).
    expect(find.text('2'), findsOneWidget);
    // Tapping the single marker (c3) on the rail focuses it.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('today_health_recording_rail')),
        matching: find.bySemanticsLabel(RegExp('Conv c3')),
      ),
    );
    expect(focused, 'c3');
  });
}

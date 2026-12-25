import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/schema/daily_summary.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversations/conversations_page.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('DayFullSummaryRow renders emoji-free aligned headline and handles tap', (tester) async {
    var tapped = 0;
    final summary = DailySummary(
      id: 'ds-1',
      date: '2026-12-18',
      createdAt: DateTime(2026, 12, 18, 22),
      headline: '漕河泾出海会：手环项目对接增长与融资',
      overview: '完成核心资源对接',
      dayEmoji: '🤔',
      stats: DayStats(totalConversations: 5, totalDurationMinutes: 120),
    );

    await tester.pumpWidget(
      _wrap(DayFullSummaryRow(summary: summary, generating: false, onTap: () => tapped++)),
    );
    await tester.pumpAndSettle();

    expect(find.text('全天'), findsOneWidget);
    expect(find.text('总结'), findsOneWidget);
    expect(find.text('漕河泾出海会：手环项目对接增长与融资'), findsOneWidget);
    expect(find.text('🤔'), findsNothing);
    await tester.tap(find.byType(DayFullSummaryRow));
    expect(tapped, 1);
  });

  testWidgets('DaySummaryHeaderAction renders quiet trigger and disables tap while generating', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      _wrap(DaySummaryHeaderAction(generating: false, onTap: () => tapped++)),
    );
    expect(find.text('总结'), findsOneWidget);
    await tester.tap(find.byType(DaySummaryHeaderAction));
    expect(tapped, 1);

    await tester.pumpWidget(
      _wrap(DaySummaryHeaderAction(generating: true, onTap: () => tapped++)),
    );
    await tester.pump();
    expect(find.text('总结中'), findsOneWidget);
    await tester.tap(find.byType(DaySummaryHeaderAction));
    expect(tapped, 1);
  });
}

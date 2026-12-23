import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversations/widgets/conversation_list_item.dart';
import 'package:omi/pages/conversations/widgets/memory_calendar_sheet.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_health.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/platform/platform_manager.dart';

class _FakeHealth extends Es100HealthController {
  _FakeHealth({
    this.isConnected = true,
    this.samples = const {},
  });

  final bool isConnected;
  final Map<Es100HealthMetric, List<Es100HealthSample>> samples;
  int refreshCalls = 0;

  @override
  bool get connected => isConnected;

  @override
  ({DateTime readAt, Es100HealthSnapshot data})? recordFor(DateTime day) => null;

  @override
  List<Es100HealthSample> samplesDuring(ServerConversation conversation, Es100HealthMetric metric) =>
      samples[metric] ?? const [];

  @override
  Future<void> refreshDay(DateTime day) async {
    refreshCalls++;
  }
}

Widget _wrap({
  required Widget child,
  Locale locale = const Locale('zh'),
  TargetPlatform platform = TargetPlatform.iOS,
}) {
  OmiColors.active = OmiPalette.light;
  return MaterialApp(
    locale: locale,
    theme: ThemeData(brightness: Brightness.light, platform: platform),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  setUpAll(() {
    PlatformManager.initializeForLocalHarness();
    Env.overrideApiBaseUrl('http://127.0.0.1:9/');
  });

  tearDownAll(() {
    Env.clearApiBaseUrlOverrideForTesting();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    OmiColors.active = OmiPalette.light;
  });

  test('memoryCalendarLevel and streak calculations', () {
    expect(memoryCalendarLevel(0), 0);
    expect(memoryCalendarLevel(1), 1);
    expect(memoryCalendarLevel(2), 2);
    expect(memoryCalendarLevel(3), 3);
    expect(memoryCalendarLevel(4), 3);
    expect(memoryCalendarLevel(5), 4);
    expect(memoryCalendarLevel(12), 4);

    final today = DateTime(2026, 12, 23);
    final counts = <DateTime, int>{
      DateTime(2026, 12, 23): 1,
      DateTime(2026, 12, 22): 3,
      DateTime(2026, 12, 21): 2,
      DateTime(2026, 12, 19): 5,
    };
    expect(memoryCalendarStreak(counts, today), 3);
    expect(memoryCalendarLitDaysInWindow(counts, endDay: today, weeks: 16), 4);

    // If today is not yet lit, yesterday's ongoing streak is preserved.
    final countsWithoutToday = <DateTime, int>{
      DateTime(2026, 12, 22): 2,
      DateTime(2026, 12, 21): 1,
    };
    expect(memoryCalendarStreak(countsWithoutToday, today), 2);
  });

  testWidgets('MemoryCalendarSheet renders heatmap, streak, month nav, confirm, and clear', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final today = DateTime(2026, 12, 23);
    final counts = <DateTime, int>{
      DateTime(2026, 12, 22): 3,
      DateTime(2026, 12, 21): 1,
      DateTime(2026, 11, 15): 4,
    };
    final seconds = <DateTime, int>{
      DateTime(2026, 12, 22): 600,
    };
    MemoryCalendarSelection? lastSelection;

    await tester.pumpWidget(
      _wrap(
        child: MemoryCalendarSheet(
          initialDate: today,
          maxDate: today,
          activeFilterDate: DateTime(2026, 12, 22),
          dailyCounts: counts,
          dailySeconds: seconds,
          hasMoreHistory: true,
          onConfirm: (s) => lastSelection = s,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('记忆日历'), findsOneWidget);
    expect(find.text('近 20 周点亮 3 天'), findsOneWidget);
    expect(find.text('连续 2 天'), findsOneWidget);
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.text('基于已加载的记录'), findsOneWidget);

    // Heatmap grid should span across the card width with no large right-side gap.
    final gridRect = tester.getRect(find.byKey(const Key('memory_calendar_heatmap_grid')));
    expect(gridRect.right, greaterThan(340));

    await tester.tap(find.byKey(const Key('memory_calendar_day_2026_12_22')));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 条记忆'), findsOneWidget);

    await tester.tap(find.byKey(const Key('memory_calendar_prev_month')));
    await tester.pumpAndSettle();
    expect(find.text('2026年11月'), findsOneWidget);

    await tester.tap(find.byKey(const Key('memory_calendar_confirm')));
    await tester.pumpAndSettle();
    expect(lastSelection, equals((date: DateTime(2026, 12, 22), clearFilter: false)));

    await tester.tap(find.byKey(const Key('memory_calendar_clear')));
    await tester.pumpAndSettle();
    expect(lastSelection, equals((date: null, clearFilter: true)));
  });

  testWidgets(
    'es100HeartRateState maps ranges and groupedInDayCard shows text status without star, BPM, or mood',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final start = DateTime(2026, 12, 22, 18, 18);
      Es100HealthSample sample(int bpm, int offsetSec) =>
          (timestamp: start.millisecondsSinceEpoch ~/ 1000 + offsetSec, value: bpm, secondary: null);

      final conv = ServerConversation(
        id: 'conv_grouped_1',
        createdAt: start,
        startedAt: start,
        finishedAt: start.add(const Duration(minutes: 7)),
        structured: Structured(
          '唯心与唯物讨论',
          '谈话涉及王阳明思想与日常例子。',
        ),
      );
      final heartSamples = <Es100HealthSample>[
        sample(78, 0),
        sample(88, 180),
      ];
      final moodSamples = <Es100HealthSample>[
        (timestamp: start.millisecondsSinceEpoch ~/ 1000 + 60, value: 0, secondary: null),
      ];
      final health = _FakeHealth(samples: {
        Es100HealthMetric.heart: heartSamples,
        Es100HealthMetric.mood: moodSamples,
      });
      addTearDown(health.dispose);
      final provider = ConversationProvider();
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<ConversationProvider>.value(
          value: provider,
          child: _wrap(
            child: Builder(builder: (context) {
              expect(es100HeartRateState(context, const []), isNull);
              expect(es100HeartRateState(context, [sample(108, 0)])!.label, '高能');
              expect(es100HeartRateState(context, [sample(95, 0)])!.label, '投入');
              expect(es100HeartRateState(context, [sample(83, 0)])!.label, '专注');
              expect(es100HeartRateState(context, [sample(70, 0)])!.label, '从容');
              expect(es100HeartRateState(context, [sample(60, 0)])!.label, '放松');
              return ConversationListItem(
                conversation: conv,
                date: DateUtils.dateOnly(start),
                conversationIdx: 0,
                showSummary: true,
                groupedInDayCard: true,
                health: health,
              );
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('唯心与唯物讨论'), findsOneWidget);
      expect(find.text('谈话涉及王阳明思想与日常例子。'), findsOneWidget);
      expect(find.text('专注'), findsOneWidget);
      expect(find.byIcon(Icons.star_outline_rounded), findsNothing);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.text('88'), findsNothing);
      expect(find.text('平和'), findsNothing);
    },
  );

  testWidgets(
    'TodayHealthOverview shows warm wear-band reminder card when connected with no data today',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final today = DateUtils.dateOnly(DateTime.now());
      final health = _FakeHealth(isConnected: true);
      addTearDown(health.dispose);

      await tester.pumpWidget(
        _wrap(
          child: TodayHealthOverview(
            health: health,
            day: today,
            conversations: const [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('today_health_empty_prompt')), findsOneWidget);
      expect(find.text('记得佩戴手环，别遗漏今天的重要细节'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('today_health_empty_refresh')));
      await tester.pumpAndSettle();
      expect(health.refreshCalls, 1);
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/memories.dart';
import 'package:omi/backend/http/api/users.dart' show RegenerateDailySummaryResult;
import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/backend/http/api_result.dart';
import 'package:omi/backend/schema/action_item.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/conversation_speakers.dart';
import 'package:omi/backend/schema/daily_summary.dart';
import 'package:omi/backend/schema/memory.dart';
import 'package:omi/backend/schema/memory_review.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/action_items/day_tasks_page.dart';
import 'package:omi/pages/conversations/day_conversations_page.dart';
import 'package:omi/pages/conversations/widgets/daily_summaries_list.dart' show parseRecapDate;
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/settings/daily_summary_detail_page.dart';
import 'package:omi/providers/memories_provider.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/services/recap_events.dart' show startRecapRegeneration;
import 'package:omi/widgets/components/memory_review_card.dart';

class _FakeDailyHealth extends Es100HealthController {
  _FakeDailyHealth({required this.record, required this.hrDuring});
  final ({Es100HealthSnapshot data, DateTime readAt}) record;
  final List<Es100HealthSample> hrDuring;

  @override
  ({Es100HealthSnapshot data, DateTime readAt})? recordFor(DateTime day) => record;

  @override
  List<Es100HealthSample> samplesDuring(ServerConversation conversation, Es100HealthMetric metric) =>
      metric == Es100HealthMetric.heart ? hrDuring : const [];
}

class _TestEnvFields implements EnvFields {
  @override
  String? get posthogApiKey => null;
  @override
  String? get apiBaseUrl => null;
  @override
  String? get intercomAppId => null;
  @override
  String? get intercomIOSApiKey => null;
  @override
  String? get intercomAndroidApiKey => null;
  @override
  String? get googleClientId => null;
  @override
  String? get googleClientSecret => null;
  @override
  bool? get useWebAuth => false;
  @override
  bool? get useAuthCustomToken => false;
}

void main() {
  // The journey preview builds proxy URLs from Env.apiBaseUrl (per-isolate statics).
  setUpAll(() => Env.init(_TestEnvFields()));

  testWidgets('renders journey locations as compact accessible map rows', (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(summaryId: 'summary-1', summary: _summary()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    final firstRow = find.byKey(const ValueKey('daily_summary_location_row_0'));
    final secondRow = find.byKey(const ValueKey('daily_summary_location_row_1'));
    final contentWidth = tester.getSize(find.byType(Scaffold)).width - 40;

    expect(firstRow, findsOneWidget);
    expect(secondRow, findsOneWidget);
    expect(tester.getSize(firstRow).width, contentWidth);
    expect(tester.getSize(firstRow).height, lessThan(60));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Office'), findsOneWidget);

    final rowSemantics = tester.widget<Semantics>(find.ancestor(of: firstRow, matching: find.byType(Semantics)).first);
    expect(rowSemantics.properties.label, 'Home, 8AM');
    expect(rowSemantics.properties.button, isTrue);
    expect(rowSemantics.properties.onTap, isNotNull);
    semantics.dispose();
  });

  testWidgets('empty-address pins at distinct GPS points render as separate Unknown rows', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(
          summaryId: 'summary-empty-addr',
          summary: _summary(
            locations: [
              LocationPin(latitude: 37.7749, longitude: -122.4194, time: '08:00'),
              LocationPin(latitude: 37.7849, longitude: -122.4094, time: '10:00'),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byKey(const ValueKey('daily_summary_location_row_0')), findsOneWidget);
    expect(find.byKey(const ValueKey('daily_summary_location_row_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('daily_summary_location_row_2')), findsNothing);
    expect(find.text('Unknown'), findsNWidgets(2));
  });

  testWidgets('memories learned render as review rows above the prose learnings', (tester) async {
    final memoriesProvider = MemoriesProvider(
      fetchMemoriesRequest: ({int limit = 100, int offset = 0, bool thisDeviceOnly = false}) async =>
          GetMemoriesResult([
        Memory(
          id: 'mem-1',
          uid: 'summary-user',
          content: 'Prefers async standups',
          category: MemoryCategory.system,
          createdAt: DateTime.utc(2026, 7, 15),
          updatedAt: DateTime.utc(2026, 7, 15),
          visibility: MemoryVisibility.private,
        ),
      ], true),
      fetchLedgerHistoryRequest: ({int limit = 500, int offset = 0}) async =>
          const GetLedgerHistoryResult([], supported: true),
      reviewMemoryRequest: (id, value) async => true,
      editMemoryRequest: (id, value) async => const EditMemoryResult(persisted: true),
    );
    addTearDown(memoriesProvider.dispose);
    await memoriesProvider.loadMemories();

    await tester.pumpWidget(
      ChangeNotifierProvider<MemoriesProvider>.value(
        value: memoriesProvider,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: DailySummaryDetailPage(
            summaryId: 'summary-learned',
            summary: _summary(
              locations: const [],
              memoriesLearned: const [
                MemoryReviewItem(memoryId: 'mem-1', content: 'Prefers async standups', category: 'work'),
              ],
              knowledgeNuggets: [KnowledgeNugget(insight: 'Async beats status meetings')],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byType(MemoryReviewCard), findsOneWidget);
    expect(find.byKey(const Key('memory_review_accept_mem-1')), findsOneWidget);
    expect(find.byKey(const Key('memory_review_reject_mem-1')), findsOneWidget);
    expect(find.byKey(const Key('memory_review_fix_mem-1')), findsOneWidget);
    // The LLM-prose learnings are untouched, and stay below the review rows.
    expect(find.text('Async beats status meetings'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(MemoryReviewCard)).dy,
      lessThan(tester.getTopLeft(find.text('Async beats status meetings')).dy),
    );
  });

  testWidgets('memories learned are tappable on a cold provider without the id loaded', (tester) async {
    final reviews = <String>[];
    final memoriesProvider = MemoriesProvider(
      fetchMemoriesRequest: ({int limit = 100, int offset = 0, bool thisDeviceOnly = false}) async =>
          const GetMemoriesResult([], true),
      fetchLedgerHistoryRequest: ({int limit = 500, int offset = 0}) async =>
          const GetLedgerHistoryResult([], supported: true),
      reviewMemoryRequest: (id, value) async {
        reviews.add(id);
        return true;
      },
      editMemoryRequest: (id, value) async => const EditMemoryResult(persisted: true),
    );
    addTearDown(memoriesProvider.dispose);
    // Cold start: nothing has initialised the provider and the bulk list never
    // contains the recap id.
    expect(memoriesProvider.loading, isTrue);

    await tester.pumpWidget(
      ChangeNotifierProvider<MemoriesProvider>.value(
        value: memoriesProvider,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(),
          home: DailySummaryDetailPage(
            summaryId: 'summary-cold',
            summary: _summary(
              locations: const [],
              memoriesLearned: const [
                MemoryReviewItem(memoryId: 'mem-cold', content: 'Prefers async standups', category: 'work'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    final accept = tester.widget<InkWell>(find.byKey(const Key('memory_review_accept_mem-cold')));
    expect(accept.onTap, isNotNull);

    await tester.tap(find.byKey(const Key('memory_review_accept_mem-cold')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    expect(reviews, ['mem-cold']);
  });

  testWidgets('the conversations stat opens the day page with the recap-day bounds', (tester) async {
    final bounds = <({DateTime start, DateTime end})>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(
          summaryId: 'summary-nav',
          summary: _summary(locations: const []),
          dayConversationsFetcher: ({required endDate, limit = 50, offset = 0, required startDate}) async {
            bounds.add((start: startDate, end: endDate));
            return (items: <ServerConversation>[], ok: true, truncated: false);
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    final stat = find.byKey(const ValueKey('recap_conversations_stat'));
    expect(stat, findsOneWidget);
    final semantics = tester.widget<Semantics>(stat);
    expect(semantics.properties.label, '1 conversation');

    await tester.tap(stat);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byType(DayConversationsPage), findsOneWidget);
    // One read for the recap's background section, one for the day page; same day both times.
    expect(bounds, hasLength(2));
    for (final b in bounds) {
      expect(b.start, DateTime(2026, 7, 15));
      expect(b.end, DateTime(2026, 7, 16).subtract(const Duration(microseconds: 1)));
    }
  });

  testWidgets('the recap lists the day\'s background conversations that Home leaves out', (tester) async {
    ServerConversation convo(String id, String title, {String? salience, int minutes = 20}) {
      final start = DateTime(2026, 7, 15, 9);
      return ServerConversation(
        id: id,
        speakerResolution: const ConversationSpeakers(status: 'resolved', participantSpeakerIds: [0]),
        createdAt: start,
        structured: Structured(title, '', salience: salience),
        startedAt: start,
        finishedAt: start.add(Duration(minutes: minutes)),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(
          summaryId: 'summary-bg',
          summary: _summary(locations: const []),
          dayConversationsFetcher: ({required endDate, limit = 50, offset = 0, required startDate}) async => (
            items: [
              convo('a', 'TV in the background', salience: 'background', minutes: 29),
              convo('b', 'Planning the offsite', salience: 'highlight'),
            ],
            ok: true,
            truncated: false,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('recap_background_section')), 200);

    expect(find.text('In the background'), findsOneWidget);
    expect(find.text('TV in the background'), findsOneWidget);
    expect(find.text('29m'), findsOneWidget);
    expect(find.text('Planning the offsite'), findsNothing);
  });

  testWidgets('the tasks stat opens the day tasks page with the recap-day bounds', (tester) async {
    final bounds = <({DateTime start, DateTime end})>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(
          summaryId: 'summary-nav-tasks',
          summary: _summary(locations: const []),
          dayTasksFetcher: ({required endDate, limit = 50, offset = 0, required startDate}) async {
            bounds.add((start: startDate, end: endDate));
            return const ApiSuccess(ActionItemsResponse(actionItems: []));
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    final stat = find.byKey(const ValueKey('recap_tasks_stat'));
    expect(stat, findsOneWidget);
    final semantics = tester.widget<Semantics>(stat);
    expect(semantics.properties.label, '0 tasks');

    await tester.tap(stat);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byType(DayTasksPage), findsOneWidget);
    expect(bounds, hasLength(1));
    expect(bounds.first.start, DateTime(2026, 7, 15));
    expect(bounds.first.end, DateTime(2026, 7, 16).subtract(const Duration(microseconds: 1)));
  });

  test('impossible recap dates never parse to a navigable day', () {
    expect(parseRecapDate('2026-02-30'), isNull);
    expect(parseRecapDate('2026-13-01'), isNull);
    expect(parseRecapDate('15-07-2026'), isNull);
    expect(parseRecapDate('2026-07-15'), DateTime(2026, 7, 15));
  });

  testWidgets('shows positive desktop watching and proactive stats', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        home: DailySummaryDetailPage(
          summaryId: 'summary-stats',
          summary: _summary(
            stats: DayStats(totalConversations: 1, totalDurationMinutes: 30, watchingMinutes: 17, proactiveMoments: 9),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('17m'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders ES100 wearable health section and saves knowledge nugget to Wiki', (tester) async {
    final snap = Es100HealthSnapshot();
    snap.readings[Es100HealthMetric.steps] = (value: '6420', timestamp: null);
    final fakeHealth = _FakeDailyHealth(
      record: (data: snap, readAt: DateTime(2026, 7, 15, 22)),
      hrDuring: const [(timestamp: 1000, value: 104, secondary: null)],
    );
    final conv = ServerConversation(
      id: 'conv-peak',
      createdAt: DateTime(2026, 7, 15, 19),
      startedAt: DateTime(2026, 7, 15, 19),
      finishedAt: DateTime(2026, 7, 15, 20),
      structured: Structured('出海圆桌讨论', '讨论PMF与增长'),
    );
    String? savedTopic;
    List<String>? savedCids;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DailySummaryDetailPage(
          summaryId: 'summary-b',
          summary: _summary(
            knowledgeNuggets: [
              KnowledgeNugget(insight: '用押金加1元/天满年退降低单店试错门槛', conversationId: 'conv-peak'),
            ],
          ),
          health: fakeHealth,
          dayConversations: [conv],
          saveToWiki: ({required String topic, String? pageType, List<String>? conversationIds}) async {
            savedTopic = topic;
            savedCids = conversationIds;
            return const WikiPageDetail(
              id: 'wiki_test',
              title: '押金订阅策略',
              pageType: 'methodology',
              summary: '降低单店试错门槛',
              sourceCount: 1,
              version: 1,
              contentMd: '## 判断标准与操作步骤\n满年退押。',
              keyFacts: [],
              methodologyPoints: [],
              changeNote: '存入',
              citations: [],
              linkedNodeIds: [],
              revisions: [],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('daily_summary_wearable_section')), findsOneWidget);
    expect(find.text('6420 步'), findsOneWidget);
    expect(find.textContaining('心率峰值 104 BPM'), findsOneWidget);
    expect(find.textContaining('出海圆桌讨论'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('daily_summary_save_wiki_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('daily_summary_save_wiki_0')));
    await tester.pumpAndSettle();

    expect(savedTopic, '用押金加1元/天满年退降低单店试错门槛');
    expect(savedCids, ['conv-peak']);
    expect(find.text('押金订阅策略'), findsWidgets);
  });

  testWidgets('今日观察 parses topic title and reason and compiles only clean topic name', (tester) async {
    String? savedTopic;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DailySummaryDetailPage(
          summaryId: 'summary-topics',
          summary: _summary(
            knowledgeNuggets: [
              KnowledgeNugget(
                insight: '电商商品上架与合规审核：今日围绕主推款命名与审核反复讨论',
                conversationId: 'conv-1',
              ),
            ],
          ),
          saveToWiki: ({required topic, pageType, conversationIds}) async {
            savedTopic = topic;
            return WikiPageDetail(
              id: 'wp-topic',
              title: topic,
              pageType: pageType ?? 'methodology',
              summary: '已沉淀',
              sourceCount: 1,
              version: 1,
              contentMd: '# $topic',
              keyFacts: const [],
              methodologyPoints: const [],
              changeNote: '沉淀',
              citations: const [],
              linkedNodeIds: const [],
              revisions: const [],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今日观察'), findsOneWidget);
    expect(find.text('电商商品上架与合规审核'), findsOneWidget);
    expect(find.text('今日围绕主推款命名与审核反复讨论'), findsOneWidget);
    expect(find.text('沉淀主题'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('daily_summary_save_wiki_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('daily_summary_save_wiki_0')));
    await tester.pumpAndSettle();

    expect(savedTopic, '电商商品上架与合规审核');
  });

  testWidgets('re-entering detail page resumes in-flight regeneration banner and updates live', (tester) async {
    final completer = Completer<RegenerateDailySummaryResult>();
    final initial = DailySummary(
      id: 'summary-regen-persist',
      date: '2026-12-24',
      createdAt: DateTime(2026, 12, 24, 22),
      headline: '旧标题',
      overview: '旧概览',
      stats: DayStats(totalConversations: 3, totalDurationMinutes: 45),
    );
    final updated = DailySummary(
      id: 'summary-regen-persist',
      date: '2026-12-24',
      createdAt: DateTime(2026, 12, 24, 22),
      headline: '新标题已更新',
      overview: '新概览',
      stats: DayStats(totalConversations: 3, totalDurationMinutes: 45),
    );

    final regenFuture = startRecapRegeneration(
      'summary-regen-persist',
      runner: (_) => completer.future,
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DailySummaryDetailPage(summaryId: 'summary-regen-persist', summary: initial),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('daily_summary_regenerating_banner')), findsOneWidget);
    expect(find.text('正在重新生成全天总结…'), findsOneWidget);
    expect(find.text('旧标题'), findsWidgets);

    completer.complete(RegenerateDailySummaryResult(summary: updated));
    await regenFuture;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('daily_summary_regenerating_banner')), findsNothing);
    expect(find.text('新标题已更新'), findsWidgets);
  });
}

DailySummary _summary({
  List<LocationPin>? locations,
  List<MemoryReviewItem> memoriesLearned = const [],
  List<KnowledgeNugget> knowledgeNuggets = const [],
  DayStats? stats,
}) {
  return DailySummary(
    id: 'summary-1',
    date: '2026-07-15',
    createdAt: DateTime(2026, 7, 16),
    headline: 'A day around the city',
    overview: 'A productive day.',
    stats: stats ?? DayStats(totalConversations: 1, totalDurationMinutes: 30),
    memoriesLearned: memoriesLearned,
    knowledgeNuggets: knowledgeNuggets,
    locations: locations ??
        [
          LocationPin(latitude: 37.7749, longitude: -122.4194, address: 'Home, San Francisco', time: '08:00'),
          LocationPin(latitude: 37.7849, longitude: -122.4094, address: 'Office, San Francisco', time: '10:00'),
        ],
  );
}

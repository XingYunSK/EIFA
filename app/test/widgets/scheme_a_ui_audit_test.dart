import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/schema.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/chat/widgets/jump_to_latest_button.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_section_sources.dart';
import 'package:omi/pages/conversation_detail/widgets/note_sections_sliver.dart';
import 'package:omi/pages/conversation_detail/widgets/recording_state.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_tab.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_health.dart';
import 'package:omi/pages/memories/widgets/memory_graph_page.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/folder_provider.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/components/omi_button.dart';
import 'package:omi/ui/components/omi_filter_chip.dart';
import 'package:omi/ui/components/omi_icon_button.dart';
import 'package:omi/ui/components/omi_nav_buttons.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/audio/conversation_playback_controller.dart';
import 'package:omi/utils/conversations/conversation_title.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/widgets/transcript.dart';

import '../support/typed_action_items_screen.dart';

class _FakeHealth extends Es100HealthController {
  final Map<Es100HealthMetric, List<Es100HealthSample>> samples;
  _FakeHealth(this.samples);

  @override
  List<Es100HealthSample> samplesDuring(ServerConversation conversation, Es100HealthMetric metric) =>
      samples[metric] ?? const [];
}

Widget _app({
  required Widget child,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) {
  OmiColors.active = brightness == Brightness.dark ? OmiPalette.dark : OmiPalette.light;
  return MaterialApp(
    locale: locale,
    theme: ThemeData(
      brightness: brightness,
      platform: TargetPlatform.iOS,
    ),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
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

  tearDown(() {
    OmiColors.active = OmiPalette.light;
  });

  final iosOnly = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets(
    '1. ActionItemsPage on iOS with 2+ tasks in one section does not crash on non-uniform Border + BorderRadius',
    variant: iosOnly,
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 12);
      final items = [
        ActionItemWithMetadata(id: 't1', description: 'First task', completed: false, dueAt: today),
        ActionItemWithMetadata(id: 't2', description: 'Second task', completed: false, dueAt: today),
      ];
      final provider = ActionItemsProvider(
        getActionItems: (
                {limit = 100,
                offset = 0,
                completed,
                conversationId,
                startDate,
                endDate,
                dueStartDate,
                dueEndDate}) async =>
            ActionItemsResponse(actionItems: items),
      );
      addTearDown(provider.dispose);
      final screen = await buildTypedActionItemsScreen(provider);
      await provider.ensureLoaded();

      await tester.pumpWidget(screen);
      await tester.pumpAndSettle();

      expect(find.text('First task'), findsOneWidget);
      expect(find.text('Second task'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('2. HmGlassPill grows cleanly at 2.4x text scale without clipping', variant: iosOnly, (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        textScale: 2.4,
        child: Center(
          child: HmGlassPill(
            onTap: () {},
            child: const Text('待办 12'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pillBox = tester.getSize(find.byType(Container).first);
    final textBox = tester.getSize(find.text('待办 12'));
    expect(pillBox.height, greaterThanOrEqualTo(textBox.height),
        reason: 'HmGlassPill container height (${pillBox.height}) must accommodate scaled text (${textBox.height})');
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. RecordingState compactSingleRow does not overflow on 375pt English at 1.6x text scale',
      variant: iosOnly, (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final start = DateTime(2026, 12, 12, 14, 0);
    final conv = ServerConversation(
      id: 'c1',
      createdAt: start,
      startedAt: start,
      finishedAt: start.add(const Duration(minutes: 10)),
      structured: Structured('Test', 'Overview'),
    );
    final ts = start.millisecondsSinceEpoch ~/ 1000 + 60;
    final health = _FakeHealth({
      Es100HealthMetric.stress: [(timestamp: ts, value: 46, secondary: null)],
      Es100HealthMetric.mood: [(timestamp: ts, value: 2, secondary: null)],
    });
    final playback = ConversationPlaybackController();
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      _app(
        locale: const Locale('en'),
        textScale: 1.6,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: RecordingState(
            conversation: conv,
            health: health,
            heart: const [],
            playback: playback,
            onPlay: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('4. MemoryGraphPage constellation inspector & zoom pill do not overflow on 375pt at 1.8x text scale',
      variant: iosOnly, (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _app(
        locale: const Locale('zh'),
        textScale: 1.8,
        child: MemoryGraphPage(
          constellation: true,
          showBackButton: false,
          onToggleDockWiki: () {},
          loadGraph: () async => {
            'nodes': [
              {
                'id': 'n1',
                'label': '这是一个非常非常长的记忆星云主题节点名称用来测试排版截断',
                'node_type': 'concept',
                'memory_ids': ['m1'],
              },
              {
                'id': 'n2',
                'label': '蓝牙协议',
                'node_type': 'concept',
                'memory_ids': ['m2'],
              },
            ],
            'edges': [
              {'source_id': 'n1', 'target_id': 'n2', 'label': '关联'},
            ],
            'node_count': 2,
            'truncated': false,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('constellation_node_wiki_button')), findsOneWidget);
  });

  testWidgets('5. ChatJumpToLatestButton in dark mode has readable pill fill (>= 0.7 alpha) and no light shadow',
      variant: iosOnly, (tester) async {
    await tester.pumpWidget(
      _app(
        brightness: Brightness.dark,
        child: Center(child: ChatJumpToLatestButton(label: 'Latest', onTap: () {})),
      ),
    );
    await tester.pumpAndSettle();

    final container = tester.widget<Container>(find.descendant(
      of: find.byType(ChatJumpToLatestButton),
      matching: find.byType(Container),
    ));
    final deco = container.decoration as BoxDecoration;
    expect(deco.color!.a, greaterThanOrEqualTo(0.7),
        reason: 'Floating jump-to-latest pill over scrolling text in dark mode must not be 9.5% translucent');
    expect(deco.boxShadow, isNull);
  });

  testWidgets('6. SummaryTab header row does not overflow at 375pt English 1.6x text scale & dark toggle is distinct',
      variant: iosOnly, (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final conv = ServerConversation(
      id: 'c-sum',
      createdAt: DateTime(2026, 12, 12, 14, 0),
      startedAt: DateTime(2026, 12, 12, 14, 0),
      finishedAt: DateTime(2026, 12, 12, 14, 15),
      status: ConversationStatus.completed,
      structured: Structured('Design Review', 'Summary overview text'),
    );
    final detailProvider = ConversationDetailProvider();
    detailProvider.selectedDate = conversationLocalDayKey(conv.createdAt);
    detailProvider.setCachedConversation(conv);
    final convoProvider = ConversationProvider();
    final connectivity = ConnectivityProvider();
    addTearDown(() {
      detailProvider.dispose();
      convoProvider.dispose();
      connectivity.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ConversationDetailProvider>.value(value: detailProvider),
          ChangeNotifierProvider<ConversationProvider>.value(value: convoProvider),
          ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity),
        ],
        child: _app(
          locale: const Locale('en'),
          textScale: 1.6,
          brightness: Brightness.dark,
          child: const SummaryTab(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('summary_add_template_button')), findsOneWidget);
    expect(find.text('Minutes'), findsOneWidget);
    expect(find.text('Outline'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);

    // Active toggle container in dark mode must use opaque segmentedThumb, not translucent glassStrong.
    final activePill = tester.widget<Container>(find.ancestor(
      of: find.text('Minutes'),
      matching: find.byType(Container),
    ).first);
    final activeDeco = activePill.decoration as BoxDecoration;
    expect(activeDeco.color, equals(HmColors.segmentedThumb));
    expect(activeDeco.color!.a, greaterThanOrEqualTo(0.9));
  });

  testWidgets('7. ConversationDetailPage on iOS uses OmiBackButton.circled with frosted border/shadow and pops route',
      variant: iosOnly, (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final conversations = ConversationProvider(isSignedIn: () => false);
      final apps = AppProvider();
      final detail = ConversationDetailProvider();
      final folders = FolderProvider(foldersFetcher: () async => []);
      final connectivity = ConnectivityProvider();
      final item = ServerConversation(
        id: 'detail-${brightness.name}',
        createdAt: DateTime(2026, 12, 12, 14, 0),
        startedAt: DateTime(2026, 12, 12, 14, 0),
        finishedAt: DateTime(2026, 12, 12, 14, 15),
        status: ConversationStatus.completed,
        structured: Structured('Morning Sync', 'Overview text'),
      );
      conversations.conversations = [item];
      conversations.groupedConversations = {conversationLocalDayKey(item.createdAt): [item]};
      conversations.conversationDetailsFetcherOverride = (id) async => item;
      detail.setProviders(apps, conversations);
      detail.selectedDate = conversationLocalDayKey(item.createdAt);
      detail.setCachedConversation(item);
      addTearDown(() {
        detail.dispose();
        conversations.dispose();
        apps.dispose();
        folders.dispose();
        connectivity.dispose();
      });

      OmiColors.active = brightness == Brightness.dark ? OmiPalette.dark : OmiPalette.light;
      await tester.pumpWidget(
        MultiProvider(
          key: ValueKey(brightness),
          providers: [
            ChangeNotifierProvider<ConversationDetailProvider>.value(value: detail),
            ChangeNotifierProvider<ConversationProvider>.value(value: conversations),
            ChangeNotifierProvider<AppProvider>.value(value: apps),
            ChangeNotifierProvider<FolderProvider>.value(value: folders),
            ChangeNotifierProvider<ConnectivityProvider>.value(value: connectivity),
          ],
          child: MaterialApp(
            theme: ThemeData(brightness: brightness, platform: TargetPlatform.iOS),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ConversationDetailPage(key: ValueKey(item.id), conversation: item),
                      ),
                    ),
                    child: const Text('Open Detail'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Detail'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(tester.takeException(), isNull);
      final backFinder = find.byType(OmiBackButton);
      expect(backFinder, findsOneWidget);
      final back = tester.widget<OmiBackButton>(backFinder);
      expect(back.circled, isTrue);
      expect(back.color, equals(HmColors.text));
      expect(back.fillColor, equals(brightness == Brightness.dark ? HmColors.card : HmColors.glassStrong));

      // Verify the actual painted circle matches HmGlassIconButton border + shadow parity.
      final circle = tester.widget<Container>(find.descendant(
        of: find.descendant(of: backFinder, matching: find.byType(OmiIconButton)),
        matching: find.byType(Container),
      ));
      final deco = circle.decoration as BoxDecoration;
      expect(deco.color, equals(brightness == Brightness.dark ? HmColors.card : HmColors.glassStrong));
      expect(
        deco.border,
        equals(Border.all(color: brightness == Brightness.dark ? HmColors.cardBorder : HmColors.glassBorder, width: 1)),
      );
      expect(deco.boxShadow, equals(brightness == Brightness.dark ? null : HmColors.cardShadow));

      // Tapping OmiBackButton pops back to the previous route via Navigator.maybePop.
      await tester.tap(backFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Open Detail'), findsOneWidget);
      expect(find.byType(ConversationDetailPage), findsNothing);
    }
  });

  testWidgets('8. TodayHealthOverview hero HmCard renders opaque HmColors.card in dark mode and HmColors.glass in light',
      variant: iosOnly, (tester) async {
    final health = _FakeHealth(const {});
    addTearDown(health.dispose);
    final day = DateTime(2026, 12, 12);
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          child: ListView(
            children: [
              TodayHealthOverview(
                key: ValueKey(brightness),
                health: health,
                day: day,
                conversations: const [],
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final box = tester.widget<DecoratedBox>(find.descendant(
        of: find.byType(HmCard).first,
        matching: find.byType(DecoratedBox),
      ).first);
      final deco = box.decoration as BoxDecoration;
      expect(deco.color, equals(brightness == Brightness.dark ? HmColors.card : HmColors.glass));
      if (brightness == Brightness.dark) {
        expect(deco.color!.a, equals(1.0));
        expect(deco.boxShadow, isNull);
      }
    }
  });

  testWidgets('9. WikiLibraryPage in dark mode uses opaque HmColors.card on filter chips, distill toggle, and badge contrast',
      variant: iosOnly, (tester) async {
    const samplePages = [
      WikiPageSummary(
        id: 'w1',
        title: 'Protocol',
        pageType: 'methodology',
        summary: 'Summary text',
        sourceCount: 2,
        version: 1,
      ),
    ];
    const sampleSuggestions = [
      WikiSuggestion(
        pageId: 'w2',
        nodeId: 'n2',
        title: 'Topic',
        pageType: 'entity',
        recordingCount: 2,
        degree: 3,
        hasPage: false,
      ),
    ];

    await tester.pumpWidget(
      _app(
        locale: const Locale('en'),
        brightness: Brightness.dark,
        child: WikiLibraryPage(
          loadLibrary: ({String? pageType}) async =>
              const WikiLibraryData(pages: samplePages, suggestions: sampleSuggestions),
          loadPage: (_) async => throw UnimplementedError(),
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async =>
              throw UnimplementedError(),
          distill: () async => const WikiDistillResult(compiledCount: 0, alreadyUpToDate: true, pages: [], errors: []),
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Filter chips use opaque HmColors.card when idle in dark mode.
    final chips = tester.widgetList<OmiFilterChip>(find.byType(OmiFilterChip));
    expect(chips, isNotEmpty);
    for (final chip in chips) {
      expect(chip.idleFill, equals(HmColors.card));
      expect(chip.idleFill!.a, equals(1.0));
    }

    // Distill toggle button uses opaque HmColors.card background in dark mode.
    final distillBtn = tester.widget<OmiButton>(find.byKey(const ValueKey('wiki_distill_toggle')));
    expect(distillBtn.colors?.background, equals(HmColors.card));

    // Distill suggestion badge uses dark ink on light-sky HmColors.accent in dark mode.
    final badge = tester.widget<Badge>(find.byType(Badge));
    expect(badge.backgroundColor, equals(HmColors.accent));
    expect(badge.textColor, equals(HmColors.primaryInk));

    // Expanding distill panel shows HmCard with opaque HmColors.card and no shadow.
    await tester.tap(find.byKey(const ValueKey('wiki_distill_toggle')));
    await tester.pumpAndSettle();
    final distillCard = find.ancestor(of: find.byKey(const ValueKey('wiki_distill_button')), matching: find.byType(HmCard));
    final distillBox = tester.widget<DecoratedBox>(
      find.descendant(of: distillCard, matching: find.byType(DecoratedBox)).first,
    );
    final distillDeco = distillBox.decoration as BoxDecoration;
    expect(distillDeco.color, equals(HmColors.card));
    expect(distillDeco.boxShadow, isNull);
  });

  testWidgets('10. TranscriptWidget detailCardLayout suppresses light drop shadow in dark mode',
      variant: iosOnly, (tester) async {
    final segments = [
      TranscriptSegment(
        id: 's1',
        text: 'Hello world',
        speaker: 'SPEAKER_00',
        isUser: true,
        personId: null,
        start: 0,
        end: 3,
        translations: const [],
      ),
    ];
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        _app(
          brightness: brightness,
          child: TranscriptWidget(
            key: ValueKey(brightness),
            segments: segments,
            onSegmentTap: (_) {},
            isConversationDetail: true,
            detailCardLayout: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final boxes = tester.widgetList<DecoratedBox>(
        find.descendant(of: find.byType(TranscriptWidget), matching: find.byType(DecoratedBox)),
      );
      final cardDeco = boxes
          .map((b) => b.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.borderRadius == HmCard.radius);
      expect(cardDeco.color, equals(HmColors.card));
      expect(cardDeco.boxShadow, equals(brightness == Brightness.dark ? null : HmColors.cardShadow));
    }
  });

  test('11. cleanConversationAsrStutter collapses repeated ASR tokens cleanly', () {
    expect(
      cleanConversationAsrStutter('哦，你是张总吗？对，你，你，你，你，你，你，你，你'),
      equals('哦，你是张总吗？对，你'),
    );
    expect(cleanConversationAsrStutter('日常产品评审会'), equals('日常产品评审会'));
  });

  testWidgets('12. Long detail transcript segment collapses and toggles expand/collapse on tap', variant: iosOnly,
      (tester) async {
    final longText = List.filled(24, '这是一段很长的录音转写测试文本用于验证折叠展开效果').join('，');
    final segments = [
      TranscriptSegment(
        id: 'seg-long',
        text: longText,
        speaker: 'SPEAKER_01',
        isUser: false,
        personId: null,
        start: 10,
        end: 50,
        translations: const [],
      ),
    ];

    await tester.pumpWidget(
      _app(
        locale: const Locale('zh'),
        child: TranscriptWidget(
          segments: segments,
          onSegmentTap: (_) {},
          isConversationDetail: true,
          detailCardLayout: true,
          currentSegmentId: 'seg-long',
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bodyRichTextFinder = find.descendant(of: find.byType(SelectionArea), matching: find.byType(RichText)).first;
    final toggle = find.byKey(const ValueKey('transcript_expand_seg-long'));
    expect(toggle, findsOneWidget);
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.widget<RichText>(bodyRichTextFinder).maxLines, 5);

    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(find.text('收起内容'), findsOneWidget);
    expect(tester.widget<RichText>(bodyRichTextFinder).maxLines, isNull);
  });

  testWidgets('13. NoteSectionsSliver hides listen/add-todo at rest and reveals on tap', variant: iosOnly,
      (tester) async {
    final seg = TranscriptSegment(
      id: 'seg-1',
      text: '确认起订量五百台',
      speaker: 'SPEAKER_01',
      isUser: false,
      personId: null,
      start: 5,
      end: 10,
      translations: const [],
    );
    final section = Section(
      heading: '采购合作',
      bodyMarkdown: '- 双方确认首批起订量 500 台 [seg-1]',
      sourceSegmentIds: ['seg-1'],
    );
    await tester.pumpWidget(
      _app(
        locale: const Locale('zh'),
        child: CustomScrollView(
          slivers: [
            NoteSectionsSliver(
              sections: const [Section(heading: '采购合作', bodyMarkdown: '- 双方确认首批起订量 500 台')],
              originalSections: [section],
              transcriptSegments: [seg],
              conversationId: 'conv-1',
              hasAudio: true,
              onOpenSource: (_) {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ConversationSectionSourcesButton), findsNothing);
    expect(find.text('加待办'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('summary_row_0:0')));
    await tester.pumpAndSettle();

    expect(find.byType(ConversationSectionSourcesButton), findsOneWidget);
    expect(find.text('加待办'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('summary_row_0:0')));
    await tester.pumpAndSettle();

    expect(find.byType(ConversationSectionSourcesButton), findsNothing);
    expect(find.text('加待办'), findsNothing);
  });
}

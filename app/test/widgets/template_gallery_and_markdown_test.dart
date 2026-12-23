import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/app.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/env/env.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/apps/app_detail/app_detail.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_markdown_widget.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_generation.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_mind_map_card.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_template_catalog.dart';
import 'package:omi/pages/conversation_detail/widgets/template_gallery_sheet.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/ui/omi_tokens.dart';
import 'package:omi/utils/platform/platform_manager.dart';

class _GalleryProvider extends ConversationDetailProvider {
  _GalleryProvider({
    required this.apps,
    this.onScopedReprocess,
  }) : super(
          scopedReprocess: (
            id, {
            appId,
            requireSpeakerReceipt = false,
            forceOmi = false,
            scope,
          }) async {
            onScopedReprocess?.call(id, appId, scope);
            return const ReprocessFailed();
          },
          fetchEnabledSummaryApps: () async => apps,
          fetchSuggestedSummaryApps: (_) async => apps.where((a) => a.isPopular == true).toList(),
          writePreferredSummaryApp: (_) async => true,
        );

  final List<App> apps;
  final void Function(String id, String? appId, String? scope)? onScopedReprocess;
  String? savedDefaultId;

  @override
  Future<bool> setDefaultSummaryTemplateAppId(String? appId) async {
    savedDefaultId = appId;
    return true;
  }

  @override
  List<App> get cachedEnabledConversationApps => apps;

  @override
  List<App> get cachedSuggestedApps => apps.where((a) => a.isPopular == true).toList();

  @override
  Future<void> fetchAndCacheEnabledConversationApps() async {
    notifyListeners();
  }

  @override
  Future<void> fetchAndCacheSuggestedApps() async {
    notifyListeners();
  }

  @override
  bool isSuggestedAppAvailable(String appId) => true;

  @override
  App? findAppById(String? appId) => apps.where((a) => a.id == appId).firstOrNull;
}

App _makeApp(
  String id,
  String name,
  String desc, {
  bool popular = false,
  String category = 'productivity-and-organization',
}) {
  return App(
    id: id,
    name: name,
    author: 'Hollamuse',
    description: desc,
    image: '',
    category: category,
    capabilities: {'memories'},
    enabled: true,
    isPopular: popular,
    official: true,
    deleted: false,
    ratingCount: 0,
    approved: true,
    status: 'approved',
    isPaid: false,
    isUserPaid: false,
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

  test('normalizeMarkdownForCjk fixes bold boundaries while preserving code spans', () {
    expect(normalizeMarkdownForCjk('**结论: **讨论围绕推广展开'), '**结论**:讨论围绕推广展开');
    expect(normalizeMarkdownForCjk('**现有渠道：**提到视频号'), '**现有渠道**：提到视频号');
    expect(normalizeMarkdownForCjk('**“AI”**技术演进'), '**“AI”** 技术演进');
    expect(normalizeMarkdownForCjk('保留代码 `**不要改：**内容` 原样'), '保留代码 `**不要改：**内容` 原样');
    expect(normalizeMarkdownForCjk('```\n**结论：**代码块\n```'), '```\n**结论：**代码块\n```');
  });

  test('normalizeMarkdownForCjk drops empty speaker metadata and keeps blockquote lines separate', () {
    const raw = '> **采集时间**：2026-12-22 14:43\n'
        '> **参与人**：、、、、spk_others\n'
        '> **场景**：业务讨论\n\n'
        '## 核心结论\n'
        '- 一级\n'
        '  - 二级';
    final normalized = normalizeMarkdownForCjk(raw);
    expect(normalized.contains('参与人'), isFalse);
    expect(normalized.contains('spk_others'), isFalse);
    expect(normalized.contains('> **采集时间**：2026-12-22 14:43  \n> **场景**：业务讨论'), isTrue);
    expect(normalized.contains('  - 二级'), isTrue);
  });

  test('normalizeMarkdownForCjk restores flattened bullet nesting under bold headers and colon lists', () {
    const flatSection = '''
- **现有获客与渠道状态**
- 讨论提及原先使用视频号、抖音获客。
- 一方表示当前主要依靠自身账号引流，包括：
- 账号定位；
- 选题；
- 运营流程和技能模块。
- **硬件应作为软件服务入口，而非单独卖点。**
- **依据**：团队说明目前以硬件作为入口。
- **延伸判断**：硬件更容易被拍成短视频。
''';
    final normalized = normalizeMarkdownForCjk(flatSection);
    expect(
      normalized,
      contains('- **现有获客与渠道状态**\n  - 讨论提及原先使用视频号、抖音获客。\n  - 一方表示当前主要依靠自身账号引流，包括：\n    - 账号定位；\n    - 选题；\n    - 运营流程和技能模块。'),
    );
    expect(
      normalized,
      contains('- **硬件应作为软件服务入口，而非单独卖点**。\n  - **依据**：团队说明目前以硬件作为入口。\n  - **延伸判断**：硬件更容易被拍成短视频。'),
    );

    // Already-indented blocks remain unchanged.
    const alreadyNested = '- **标题A**\n  - 已缩进项\n- 普通项';
    expect(normalizeMarkdownForCjk(alreadyNested), alreadyNested);

    // Consecutive all-bold bullets stay at level 0.
    const consecutiveBold = '- **要点A**\n- **要点B**';
    expect(normalizeMarkdownForCjk(consecutiveBold), consecutiveBold);
  });

  testWidgets('ConversationMarkdownWidget visibly indents restored sub-bullets with hollow circles', (tester) async {
    const flat = '''
- **现有获客与渠道状态**
- 讨论提及原先使用视频号、抖音获客。
- **达人置换的基本建议**
- 若产品成本可控，可优先尝试置换。
''';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: ConversationMarkdownWidget(content: flat),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final level0Finder = find.text('•');
    final level1Finder = find.text('◦');
    expect(level0Finder, findsNWidgets(2));
    expect(level1Finder, findsNWidgets(2));

    final parentDx = tester.getTopLeft(level0Finder.first).dx;
    final childDx = tester.getTopLeft(level1Finder.first).dx;
    expect(
      childDx - parentDx,
      greaterThanOrEqualTo(16.0),
      reason: 'Expected nested bullet ◦ ($childDx) to indent at least 16px right of • ($parentDx)',
    );
  });

  test('reprocessQuery preserves legacy strings and appends scope when provided', () {
    expect(reprocessQuery(), '');
    expect(reprocessQuery(forceOmi: true), '?source=omi');
    expect(reprocessQuery(appId: 'omi-summary-meeting-notes'), '?app_id=omi-summary-meeting-notes');
    expect(
      reprocessQuery(appId: 'omi-summary-meeting-notes', scope: 'recording'),
      '?app_id=omi-summary-meeting-notes&scope=recording',
    );
  });

  testWidgets('ConversationMarkdownWidget renders normalized CJK bold with no literal asterisks', (tester) async {
    const sample = '''
**结论: **讨论主要围绕线上推广展开。

- **现有渠道：**提到此前通过视频号推广。
- **达人合作: **讨论了置换与付费模式。
''';
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(
          body: ConversationMarkdownWidget(content: sample),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final richTexts = tester.widgetList<RichText>(find.byType(RichText));
    final joined = richTexts.map((r) => r.text.toPlainText()).join('\n');
    expect(joined.contains('**'), isFalse, reason: 'Found raw ** in rendered markdown: $joined');
    expect(joined.contains('结论'), isTrue);
    expect(joined.contains('现有渠道'), isTrue);
  });

  testWidgets(
    'TemplateGallerySheet filters categories, toggles ES100 scope, previews, favorites, and applies',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? calledAppId;
      String? calledScope;
      final apps = [
        _makeApp('omi-summary-meeting-notes', '会议纪要', '生成详尽专业的会议纪要', popular: true),
        _makeApp('omi-summary-business-collab', '商务合作与达人对接', '聚焦渠道数据与报价', popular: true, category: 'business'),
      ];
      final t0 = DateTime(2026, 12, 23, 14, 44);
      final conv1 = ServerConversation(
        id: 'c1',
        createdAt: t0,
        startedAt: t0,
        finishedAt: t0.add(const Duration(minutes: 15)),
        structured: Structured('渠道讨论', ''),
      );
      final conv2 = ServerConversation(
        id: 'c2',
        createdAt: t0.add(const Duration(minutes: 20)),
        startedAt: t0.add(const Duration(minutes: 20)),
        finishedAt: t0.add(const Duration(minutes: 40)),
        structured: Structured('合作条款', ''),
      );
      final provider = _GalleryProvider(
        apps: apps,
        onScopedReprocess: (_, appId, scope) {
          calledAppId = appId;
          calledScope = scope;
        },
      );
      addTearDown(provider.dispose);
      provider.selectedDate = DateTime(2026, 12, 23);
      provider.setCachedConversation(conv1);

      await tester.pumpWidget(
        ChangeNotifierProvider<ConversationDetailProvider>.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            theme: ThemeData(brightness: Brightness.light, platform: TargetPlatform.iOS),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: TemplateGallerySheet(es100Chapters: [conv1, conv2]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('template_gallery_scope_toggle')), findsOneWidget);
      expect(find.text('整场合并（共 2 节）'), findsOneWidget);
      expect(find.text('会议纪要'), findsWidgets);

      // Filter by business group
      await tester.tap(find.byKey(const Key('template_group_business')));
      await tester.pumpAndSettle();
      expect(find.text('商务合作与达人对接'), findsOneWidget);
      expect(find.byKey(const Key('template_card_omi-summary-meeting-notes')), findsNothing);

      // Reset to all and open preview
      await tester.tap(find.byKey(const Key('template_group_all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template_card_omi-summary-meeting-notes')).first);
      await tester.pumpAndSettle();

      expect(find.text('输出结构预览'), findsOneWidget);
      await tester.tap(find.byKey(const Key('template_preview_favorite')));
      await tester.pumpAndSettle();
      expect(getFavoriteSummaryTemplateIds().contains('omi-summary-meeting-notes'), isTrue);

      await tester.tap(find.byKey(const Key('template_preview_set_default')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template_preview_apply')));
      await tester.pumpAndSettle();

      expect(provider.savedDefaultId, 'omi-summary-meeting-notes');
      expect(calledAppId, 'omi-summary-meeting-notes');
      expect(calledScope, 'recording');
    },
  );

  testWidgets(
    'SummaryFailureCard preserves ES100 recording scope when retrying failed reprocess',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final calls = <(String?, String?)>[];
      final apps = [
        _makeApp('omi-summary-comprehensive', '全面深度总结', '高信息密度总结', popular: true),
      ];
      final conv = ServerConversation(
        id: 'c-scope-retry',
        createdAt: DateTime(2026, 12, 23, 14, 44),
        startedAt: DateTime(2026, 12, 23, 14, 44),
        finishedAt: DateTime(2026, 12, 23, 15, 0),
        structured: Structured('渠道讨论', ''),
      );
      final provider = _GalleryProvider(
        apps: apps,
        onScopedReprocess: (_, appId, scope) => calls.add((appId, scope)),
      );
      addTearDown(provider.dispose);
      provider.selectedDate = DateTime(2026, 12, 23);
      provider.setCachedConversation(conv);

      final ok = await provider.reprocessConversation(
        appId: 'omi-summary-comprehensive',
        scope: 'recording',
      );
      expect(ok, isFalse);
      expect(provider.lastFailedReprocessAppId, 'omi-summary-comprehensive');
      expect(provider.lastFailedReprocessScope, 'recording');
      expect(provider.summaryFailure?.scope, 'recording');

      await tester.pumpWidget(
        ChangeNotifierProvider<ConversationDetailProvider>.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('zh'),
            theme: ThemeData(brightness: Brightness.light, platform: TargetPlatform.iOS),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SummaryFailureCard(failure: provider.summaryFailure!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('summary_failure_primary')));
      await tester.pumpAndSettle();

      expect(calls, [
        ('omi-summary-comprehensive', 'recording'),
        ('omi-summary-comprehensive', 'recording'),
      ]);
    },
  );

  testWidgets(
    'SummaryMindMapCard parses summary headings and opens fullscreen mind map',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const md = '''
> **采集时间**：2026-12-22 14:43

## 核心结论
产品以硬件作为入口，软件提供持续分析能力。

## 关键决策
- 聚焦高频场景
  - 门店导购分析
  - 会议纪要沉淀
- 先低成本测试再扩编

## 后续行动项
- [ ] 梳理达人置换报价
''';
      final root = parseSummaryMindMap(title: '短视频与产品讨论', markdown: md);
      expect(root.children.length, 3);
      expect(root.children[1].children.length, 2);
      expect(root.children[1].children[0].children.length, 2);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(brightness: Brightness.light, platform: TargetPlatform.iOS),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: SummaryMindMapCard(title: '短视频与产品讨论', markdown: md),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('summary_mind_map_card')), findsOneWidget);
      expect(find.text('思维导图'), findsOneWidget);

      await tester.tap(find.byKey(const Key('summary_mind_map_expand')));
      await tester.pumpAndSettle();

      expect(find.byType(SummaryMindMapFullScreenPage), findsOneWidget);
    },
  );

  testWidgets(
    'Official summary template AppDetailPage shows clean icon badge and preview without reviews',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final app = _makeApp(
        'omi-summary-comprehensive',
        '全面深度总结',
        '保留完整脉络、时间线分段、关键论据与行动项的高信息密度总结。',
        popular: true,
      );
      final appProvider = AppProvider();
      addTearDown(appProvider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: appProvider,
          child: MaterialApp(
            locale: const Locale('zh'),
            theme: ThemeData(brightness: Brightness.light, platform: TargetPlatform.iOS),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppDetailPage(
              app: app,
              preventAutoOpenHomePage: true,
              detailReader: (_) async => app,
              appDetailsLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全面深度总结'), findsOneWidget);
      expect(find.text('模版说明'), findsOneWidget);
      expect(find.text('输出结构预览'), findsOneWidget);
      expect(find.text('评分和评论'), findsNothing);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
    },
  );
}

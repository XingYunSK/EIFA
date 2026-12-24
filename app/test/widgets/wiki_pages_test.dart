import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/folder.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/platform/platform_manager.dart';

const _samplePages = [
  WikiPageSummary(
    id: 'wiki_hw',
    title: '硬件采购方法论',
    pageType: 'methodology',
    summary: '硬件量产与供应商谈判的核心原则与清单。',
    sourceCount: 3,
    version: 2,
    methodologyPoints: ['先谈500台起订量与打样测试，再签正式协议'],
    keyFacts: ['硬件单机成本约85元'],
  ),
  WikiPageSummary(
    id: 'wiki_band',
    title: '手环',
    pageType: 'entity',
    summary: '自研穿戴手环产品，重点关注表带适配与APP联调。',
    sourceCount: 2,
    version: 1,
  ),
];

const _sampleSuggestions = [
  WikiSuggestion(
    pageId: 'wiki_sdk',
    nodeId: 'node_sdk',
    title: '移动 SDK',
    pageType: 'entity',
    recordingCount: 2,
    degree: 4,
    hasPage: false,
  ),
];

const _sampleDetail = WikiPageDetail(
  id: 'wiki_sdk',
  title: '移动 SDK',
  pageType: 'entity',
  summary: 'SDK 本身免费开放，技术对接需达到起订量要求。',
  sourceCount: 1,
  version: 2,
  contentMd: '## 核心定位\n用于硬件与移动 App 对接 [1]。\n\n## 沉淀经验\n- 先确认商务起订量再排研发资源 [1]。',
  keyFacts: ['移动 SDK 本身不收费 [1]', '技术对接需约定起订量 [1]'],
  methodologyPoints: ['技术对接前先对齐起订量与交付边界'],
  changeNote: '补充商务起订量条件',
  citations: [],
  linkedNodeIds: ['node_sdk'],
  revisions: [
    WikiRevision(version: 1, changeNote: '初始建页', summary: '初版概况'),
  ],
);

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    PlatformManager.initializeForLocalHarness();
  });

  testWidgets('WikiLibraryPage filters by type and compiles custom topic without suggestion chips', (tester) async {
    String? compiledTopic;
    String? compiledType;
    await tester.pumpWidget(
      _wrap(
        WikiLibraryPage(
          loadLibrary: ({String? pageType}) async {
            final filtered =
                pageType == null ? _samplePages : _samplePages.where((p) => p.pageType == pageType).toList();
            return WikiLibraryData(pages: filtered, suggestions: _sampleSuggestions);
          },
          loadPage: (_) async => _sampleDetail,
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async {
            compiledTopic = topic;
            compiledType = pageType;
            return _sampleDetail;
          },
          distill: () async => const WikiDistillResult(compiledCount: 0, alreadyUpToDate: true, pages: [], errors: []),
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('硬件采购方法论'), findsOneWidget);
    expect(find.text('手环'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wiki_distill_toggle')));
    await tester.pumpAndSettle();
    // Suggestion chip row (抖音/软件/用户/美国/移动 SDK) is removed.
    expect(find.text('移动 SDK (2)'), findsNothing);
    expect(find.text('待生成或更新的主题'), findsNothing);
    expect(find.text('自定义主题'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('wiki_distill_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('知识库已是最新'), findsOneWidget);

    await tester.tap(find.text('方法论').first);
    await tester.pumpAndSettle();
    expect(find.text('硬件采购方法论'), findsOneWidget);
    expect(find.text('手环'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('wiki_distill_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('wiki_custom_topic_input')), '出海冷启动');
    await tester.tap(find.byKey(const ValueKey('wiki_custom_topic_submit')));
    await tester.pumpAndSettle();
    expect(compiledTopic, '出海冷启动');
    expect(compiledType, 'methodology');
    expect(find.text('沉淀原则'), findsOneWidget);
    expect(find.text('关键数据与事实'), findsOneWidget);
  });

  testWidgets('WikiLibraryPage ignores empty custom topic and shows friendly message on no_wiki_evidence',
      (tester) async {
    var compileCalls = 0;
    await tester.pumpWidget(
      _wrap(
        WikiLibraryPage(
          loadLibrary: ({String? pageType}) async =>
              const WikiLibraryData(pages: _samplePages, suggestions: _sampleSuggestions),
          loadPage: (_) async => _sampleDetail,
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async {
            compileCalls += 1;
            throw const WikiApiException(statusCode: 404, detail: 'no_wiki_evidence');
          },
          distill: () async => const WikiDistillResult(compiledCount: 0, alreadyUpToDate: true, pages: [], errors: []),
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('wiki_distill_toggle')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('wiki_custom_topic_submit')));
    await tester.pumpAndSettle();
    expect(compileCalls, 0);

    await tester.tap(find.byKey(const ValueKey('wiki_custom_type_entity')));
    await tester.enterText(find.byKey(const ValueKey('wiki_custom_topic_input')), '火星移民');
    await tester.tap(find.byKey(const ValueKey('wiki_custom_topic_submit')));
    await tester.pumpAndSettle();
    expect(compileCalls, 1);
    expect(find.text('录音中暂未找到与「火星移民」相关的内容'), findsOneWidget);
  });

  testWidgets('WikiPageDetailPage renders Markdown, principles, facts, and revisions sheet', (tester) async {
    await tester.pumpWidget(
      _wrap(
        WikiPageDetailPage(
          pageId: 'wiki_sdk',
          loadPage: (_) async => _sampleDetail,
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async =>
              _sampleDetail,
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('移动 SDK'), findsWidgets);
    expect(find.text('v2'), findsOneWidget);
    expect(find.textContaining('• 移动 SDK 本身不收费', findRichText: true), findsOneWidget);
    expect(find.text('• 技术对接前先对齐起订量与交付边界'), findsOneWidget);
    expect(find.textContaining('本次沉淀：'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('wiki_revisions_chip')));
    await tester.pumpAndSettle();
    expect(find.text('历史版本'), findsOneWidget);
    expect(find.text('补充商务起订量条件'), findsOneWidget);
    expect(find.text('初始建页'), findsOneWidget);
  });

  testWidgets('WikiPageDetailPage unfolds body, folds >5 list items, greys citations, and localizes system folders',
      (tester) async {
    final longDetail = WikiPageDetail(
      id: 'wiki_hw',
      title: '硬件',
      pageType: 'entity',
      summary: '核心概述 [6][7][8]',
      sourceCount: 3,
      version: 2,
      contentMd: List.generate(8, (i) => '## 章节 ${i + 1}\n这是第 ${i + 1} 段用于验证默认展开行为的详细正文内容 [${i + 1}]。').join('\n\n'),
      keyFacts: const ['事实1 [1]', '事实2 [2]', '事实3 [3]', '事实4 [4]', '事实5 [5]', '事实6 [6]'],
      methodologyPoints: const ['原则1', '原则2', '原则3', '原则4', '原则5', '原则6'],
      changeNote: '不应该显示在首屏',
      citations: const [],
      linkedNodeIds: const [],
      revisions: const [],
    );

    final systemFolder = Folder(
      id: 'f_work',
      name: 'Work',
      description: 'Work, business, professional, and career-related conversations',
      color: '#3B82F6',
      icon: '💼',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      order: 0,
      isDefault: true,
      isSystem: true,
      categoryMapping: 'work',
      conversationCount: 3,
    );

    late String localizedName;
    late String? localizedDesc;

    await tester.pumpWidget(
      _wrap(
        Builder(builder: (context) {
          localizedName = systemFolder.localizedName(context);
          localizedDesc = systemFolder.localizedDescription(context);
          return WikiPageDetailPage(
            pageId: 'wiki_hw',
            initialPage: longDetail,
            loadPage: (_) async => longDetail,
            compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async =>
                longDetail,
            deletePage: (_) async {},
          );
        }),
      ),
    );
    await tester.pumpAndSettle();

    expect(localizedName, '工作');
    expect(localizedDesc, '工作、商务、专业与职业相关对话');

    // Body Markdown is unfolded by default; lists >5 items start collapsed; changeNote is hidden from hero card.
    expect(find.text('展开完整内容 ▼'), findsNothing);
    expect(find.textContaining('不应该显示在首屏'), findsNothing);
    expect(find.text('• 事实6 [6]'), findsNothing);
    expect(find.text('• 原则6'), findsNothing);

    await tester.tap(find.text('展开全部 6 条 ▼').first);
    await tester.pumpAndSettle();
    expect(find.text('• 原则6'), findsOneWidget);

    // Citation spans render with muted tertiary grey instead of bright link blue.
    Iterable<TextSpan> flattenSpans(InlineSpan span) sync* {
      if (span is TextSpan) {
        yield span;
        for (final child in span.children ?? const <InlineSpan>[]) {
          yield* flattenSpans(child);
        }
      }
    }

    final summaryCard = find.byType(HmCard).first;
    final richTexts = tester.widgetList<RichText>(find.descendant(of: summaryCard, matching: find.byType(RichText)));
    final refSpan = richTexts.expand((r) => flattenSpans(r.text)).firstWhere((s) => (s.text ?? '').contains('[6]'));
    expect(refSpan.style?.color, HmColors.textTertiary);

    // Scroll down to verify the full unfolded Markdown body (chapter 8) is directly reachable without expanding.
    await tester.scrollUntilVisible(
      find.textContaining('这是第 8 段用于验证默认展开行为', findRichText: true),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('这是第 8 段用于验证默认展开行为', findRichText: true), findsOneWidget);
  });

  testWidgets('WikiPageDetailPage renders methodology hero title, action checklist, and hides empty facts',
      (tester) async {
    const methDetail = WikiPageDetail(
      id: 'wiki_meth',
      title: 'AI产品信任边界与人机协作设计方法',
      pageType: 'methodology',
      summary: 'AI产品长期留存取决于明确边界与替代价值。',
      sourceCount: 2,
      version: 1,
      contentMd: '## 判断标准与操作步骤\n1. 先对齐任务边界 [1]。\n\n## 踩坑与反例\n- 不要只堆参数规格 [2]。',
      keyFacts: [],
      methodologyPoints: ['先定义不覆盖的范围，再讨论功能实现'],
      changeNote: '首次整理',
      citations: [],
      linkedNodeIds: [],
      revisions: [],
    );
    await tester.pumpWidget(
      _wrap(
        WikiPageDetailPage(
          pageId: 'wiki_meth',
          initialPage: methDetail,
          loadPage: (_) async => methDetail,
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async =>
              methDetail,
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AI产品信任边界与人机协作设计方法'), findsWidgets);
    expect(find.text('核心行动清单'), findsOneWidget);
    expect(find.text('关键数据与事实'), findsNothing);
    expect(find.textContaining('本次沉淀'), findsNothing);
  });

  testWidgets('WikiLibraryPage reorders filters, strips list refs, colors badges, and shows type-aware footers',
      (tester) async {
    const pages = [
      WikiPageSummary(
        id: 'wiki_meth',
        title: 'AI 产品信任边界方法论',
        pageType: 'methodology',
        summary: '明确用户任务与边界，再讨论功能实现 [7] [8]。',
        sourceCount: 4,
        version: 2,
        methodologyPoints: ['先定义不覆盖的边界，再设计核心链路 [1]'],
        keyFacts: ['留存取决于用户信任'],
      ),
      WikiPageSummary(
        id: 'wiki_topic',
        title: 'AI 录音手环',
        pageType: 'entity',
        summary: '用于日常会议与灵感的穿戴录音设备 [3]。',
        sourceCount: 3,
        version: 1,
        methodologyPoints: ['这段鸡汤不应强行出现在非方法论列表卡片里'],
        keyFacts: ['单机成本约 85 元 [2]'],
      ),
    ];

    await tester.pumpWidget(
      _wrap(
        WikiLibraryPage(
          loadLibrary: ({String? pageType}) async => const WikiLibraryData(
            pages: pages,
            suggestions: _sampleSuggestions,
          ),
          loadPage: (_) async => _sampleDetail,
          compileTopic: ({required String topic, String? pageType, String? nodeId, bool force = false}) async =>
              _sampleDetail,
          distill: () async => const WikiDistillResult(compiledCount: 0, alreadyUpToDate: true, pages: [], errors: []),
          deletePage: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter chips order: 全部 -> 方法论 -> 项目 -> 人物 -> 主题.
    final chipRects = [
      tester.getRect(find.text('全部')),
      tester.getRect(find.text('方法论').first),
      tester.getRect(find.text('项目')),
      tester.getRect(find.text('人物')),
      tester.getRect(find.text('主题').first),
    ];
    for (var i = 0; i < chipRects.length - 1; i++) {
      expect(chipRects[i].left, lessThan(chipRects[i + 1].left));
    }

    // No numeric Badge on the distill toggle; subtle ready dot & copy shown.
    expect(find.byType(Badge), findsNothing);
    expect(find.text('有新录音可沉淀'), findsOneWidget);

    // Inline [ref] markers are stripped on list card summaries and highlights.
    expect(find.textContaining('[7]'), findsNothing);
    expect(find.textContaining('[8]'), findsNothing);
    expect(find.textContaining('[3]'), findsNothing);
    expect(find.textContaining('[2]'), findsNothing);
    expect(find.text('明确用户任务与边界，再讨论功能实现。'), findsOneWidget);

    // Methodology card shows methodologyPoints; entity card shows keyFacts instead of forced methodologyPoints.
    expect(find.text('先定义不覆盖的边界，再设计核心链路'), findsOneWidget);
    expect(find.text('单机成本约 85 元'), findsOneWidget);
    expect(find.text('这段鸡汤不应强行出现在非方法论列表卡片里'), findsNothing);

    // Type badges use distinct semantic tints.
    final methCard = find.byKey(const ValueKey('wiki_meth'));
    final topicCard = find.byKey(const ValueKey('wiki_topic'));
    final methBadgeText = tester.widget<Text>(find.descendant(of: methCard, matching: find.text('方法论')));
    final topicBadgeText = tester.widget<Text>(find.descendant(of: topicCard, matching: find.text('主题')));
    expect(methBadgeText.style?.color, HmColors.methodologyInk);
    expect(topicBadgeText.style?.color, isNot(equals(methBadgeText.style?.color)));

    // KnowledgeViewTitle uses natural Chinese copy in zh locale.
    await tester.pumpWidget(_wrap(const Scaffold(body: KnowledgeViewTitle(wiki: true))));
    await tester.pumpAndSettle();
    expect(find.text('录音自动提炼'), findsOneWidget);
    expect(find.text('个人 Wiki'), findsOneWidget);
  });
}

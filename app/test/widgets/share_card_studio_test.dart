import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/schema/app.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_share_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/share_card_studio.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_template_catalog.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('zh')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  test('ShareCardContent.fromMarkdown parses social guest quote template cleanly', () {
    const markdown = '''> 嘉宾：陈总  
> 身份：抖音电商操盘手  
> 主题：硬件入口与内容增长

## 核心金句
> **硬件本身**不是终点，它是把线下高频对话变成持续服务的入口。

## 高光观点
- **先用低成本内容测试需求**：别急着铺大团队，先用轻量化测试验证真实付费意愿。
- **从策略指导走向直接给结果**：用户真正愿意买单的是省时间、立刻可用的结果。

## 对谈关键词
#硬件即入口 #内容增长 #高频刚需

## 后续互动建议
- [ ] 散会后把卡片发给陈总''';

    final content = ShareCardContent.fromMarkdown(
      conversationTitle: '渠道合作沟通',
      markdown: markdown,
      templateId: kGuestQuoteTemplateId,
      dateText: '2026年12月25日',
      locationText: '北京',
      giverName: '林晨',
    );

    expect(content.guestName, '陈总');
    expect(content.guestRole, '抖音电商操盘手');
    expect(content.topic, '硬件入口与内容增长');
    expect(content.heroQuote, '硬件本身不是终点，它是把线下高频对话变成持续服务的入口。');
    expect(content.heroQuote.contains('**'), isFalse);
    expect(content.visibleItems.length, 2);
    expect(content.visibleItems.first.title, '先用低成本内容测试需求');
    // Internal follow-up task stays hidden by default on gift quote cards.
    expect(content.items.where((i) => i.isTask).every((i) => !i.visible), isTrue);
    expect(content.tags, ['硬件即入口', '内容增长', '高频刚需']);
  });

  test('ShareCardContent.fromMarkdown strips markdown tokens for generic summaries', () {
    const markdown = '''## 核心结论
**产品方向**：先打透单一高频场景。

## 关键要点
- **定价**：硬件作为软件入口。
  - 支持订阅收费''';

    final content = ShareCardContent.fromMarkdown(
      conversationTitle: '产品评审',
      markdown: markdown,
      templateId: 'omi-summary-comprehensive',
    );

    expect(content.heroQuote.contains('**'), isFalse);
    expect(content.heroQuote.contains('##'), isFalse);
    expect(content.longBlocks.every((b) => !b.text.contains('**') && !b.text.startsWith('#')), isTrue);
    expect(defaultShareCardLayoutForTemplate('omi-summary-guest-quote'), ShareCardLayout.giftQuote);
    expect(defaultShareCardLayoutForTemplate('omi-summary-deal-consensus'), ShareCardLayout.consensus);
    expect(defaultShareCardLayoutForTemplate('omi-summary-creator-post'), ShareCardLayout.carousel);
    expect(defaultShareCardLayoutForTemplate('omi-summary-meeting-notes'), ShareCardLayout.longSummary);
  });

  testWidgets('ShareCardStudioPage switches all 4 layouts and themes without overflow', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final content = ShareCardContent.fromMarkdown(
      conversationTitle: 'AI 录音手环与内容增长',
      markdown: '''> 嘉宾：陈总  
> 身份：抖音电商操盘手  
> 主题：硬件入口与内容增长

## 核心金句
> 硬件本身不是终点，它是把线下高频对话变成持续服务的入口。

## 高光观点
- **低成本验证**：先测试真实付费意愿。
- **直接给结果**：降低小白用户操作门槛。

## 双方下一步
- [ ] 整理首批试点方案

## 对谈关键词
#硬件即入口 #内容增长 #AI工具''',
      templateId: kGuestQuoteTemplateId,
      dateText: '2026年12月25日',
      giverName: '林晨',
    );

    await tester.pumpWidget(_wrap(ShareCardStudioPage(content: content)));
    await tester.pumpAndSettle();

    expect(find.text('与 陈总 的一次对谈'), findsOneWidget);
    expect(find.textContaining('由 林晨 整理赠予'), findsOneWidget);

    await tester.tap(find.text('商务共识卡'));
    await tester.pumpAndSettle();
    expect(find.text('核心共识'), findsOneWidget);

    await tester.tap(find.text('多图滑卡'));
    await tester.pumpAndSettle();
    expect(find.textContaining('分享全部'), findsOneWidget);

    await tester.ensureVisible(find.text('精美纪要长图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('精美纪要长图'));
    await tester.pumpAndSettle();
    expect(find.text('分享高清图片'), findsOneWidget);

    // Switch theme palettes.
    await tester.tap(find.text('暗夜杂志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('微醺胶片'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('ConversationShareSheet renders 4 primary tiles in 2x2 grid', (tester) async {
    VoidCallback? tapped;
    await tester.pumpWidget(_wrap(Scaffold(
      body: ConversationShareSheet(
        conversationTitle: 'AI录音手环交流',
        metadataText: '2026年12月18日 20:46',
        visibilityLabel: '私密',
        primaryTiles: [
          ConversationShareTile(
            title: '伴手礼金句卡',
            subtitle: '送给对面嘉宾',
            icon: Icons.card_giftcard_rounded,
            accentColor: const Color(0xFFEA580C),
            onTap: () {},
          ),
          ConversationShareTile(
            title: '纪要卡片',
            subtitle: '多款样式 / 长图',
            icon: Icons.auto_awesome_mosaic_outlined,
            accentColor: Colors.indigo,
            onTap: () {},
          ),
          ConversationShareTile(
            title: '分享链接',
            subtitle: '公开访问',
            icon: Icons.link_rounded,
            accentColor: Colors.blue,
            onTap: () {},
          ),
          ConversationShareTile(
            title: '分享音频',
            subtitle: '原始录音',
            icon: Icons.graphic_eq_rounded,
            accentColor: Colors.orange,
            onTap: () {},
          ),
        ],
        onSelect: (action) => tapped = action,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('伴手礼金句卡'), findsOneWidget);
    expect(find.text('纪要卡片'), findsOneWidget);
    expect(find.text('分享链接'), findsOneWidget);
    expect(find.text('分享音频'), findsOneWidget);
    final giftPos = tester.getTopLeft(find.text('伴手礼金句卡'));
    final linkPos = tester.getTopLeft(find.text('分享链接'));
    // Second row sits strictly below the first row (2x2 grid).
    expect(linkPos.dy, greaterThan(giftPos.dy));
    await tester.tap(find.text('伴手礼金句卡'));
    expect(tapped, isNotNull);
  });

  test('reprocessQuery encodes target_speaker and depth and catalog registers roundtable templates', () {
    final query = reprocessQuery(
      appId: kGuestQuoteTemplateId,
      scope: 'recording',
      targetSpeaker: '凯特琳',
      depth: 'detailed',
    );
    expect(query, contains('app_id=omi-summary-guest-quote'));
    expect(query, contains('scope=recording'));
    expect(query, contains('target_speaker='));
    expect(query, contains('depth=detailed'));

    final forum = summaryTemplateMetaFor(App(
      id: 'omi-summary-panel-forum',
      name: '圆桌论坛与峰会',
      uid: null,
      private: false,
      approved: true,
      status: 'approved',
      category: 'meetings-and-roundtables',
      author: 'Hollamuse',
      description: 'desc',
      image: '',
      capabilities: const {'memories'},
      deleted: false,
      enabled: true,
      isPaid: false,
      isUserPaid: false,
      ratingCount: 0,
    ));
    expect(forum.group, SummaryTemplateGroup.meeting);
    expect(forum.popular, isTrue);

    expect(isSocialShareTemplateId('omi-summary-event-card'), isTrue);
    expect(defaultShareCardLayoutForTemplate('omi-summary-event-card'), ShareCardLayout.carousel);
  });

  test('extractGiftCardSpeakerOptions extracts panel forum summary guests and deduplicates roles', () {
    const panelMarkdown = '''> **主持人**：Jill（Hyper 3D 负责人）
> **嘉宾**：杨晨（Grace，漕河泾开发区）；林薇（Vera 创始人）；刘洋（聚脑磐石）；凯特琳（Caitlin，Cloud Hunt 联合创始人）；Aha Creator 联合创始人（姓名未能确认）

## 活动概览与主线议题
讨论全球化策略。

## 嘉宾观点分述

### 杨晨（Grace）· 漕河泾开发区出海业务负责人
- 园区出海服务能力

### 凯特琳 · Cloud Hunt 联合创始人
- 满意后付费机制''';

    final options = extractGiftCardSpeakerOptions(
      segments: const [
        (text: '这段没有名字', speakerId: 14, personId: null, isUser: false),
        (text: '另一段也没有名字', speakerId: 35, personId: null, isUser: false),
        (text: '第三段碎片发言', speakerId: 42, personId: null, isUser: false),
      ],
      summaryMarkdowns: const [panelMarkdown],
      zh: true,
    );

    final names = options.map((o) => o.displayName).toList();
    expect(names, containsAll(['Jill', '杨晨（Grace）', '林薇', '刘洋', '凯特琳（Caitlin）']));
    // Deduplicated 杨晨 appears only once, with the richer heading role.
    final yangEntries = options.where((o) => o.displayName.startsWith('杨晨')).toList();
    expect(yangEntries.length, 1);
    expect(yangEntries.first.role, '漕河泾开发区出海业务负责人');
    // No fragmented raw speaker IDs or generic guest placeholders.
    expect(names.any((n) => n.contains('43') || n.startsWith('发言人') || n.startsWith('嘉宾 ')), isFalse);
    expect(options.every((o) => o.isNamed), isTrue);
  });

  test('extractGiftCardSpeakerOptions parses transcript self-intros and ignores false positives', () {
    final options = extractGiftCardSpeakerOptions(
      segments: const [
        (text: '哈喽大家好，我是凯特琳，是cloud hunt的联合创始人', speakerId: 14, personId: null, isUser: false),
        (text: '好大家好我叫杨晨大家可以叫我Grace', speakerId: 1, personId: null, isUser: false),
        (text: '我是觉得这个方向很好，值得继续推进', speakerId: 42, personId: null, isUser: false),
      ],
      zh: true,
    );

    final names = options.map((o) => o.displayName).toList();
    expect(names, containsAll(['凯特琳', '杨晨']));
    expect(names.any((n) => n.contains('觉得')), isFalse);
    expect(names.any((n) => n.startsWith('发言人') || n.startsWith('嘉宾 ')), isFalse);
  });

  test('extractGiftCardSpeakerOptions assigns sequential anonymous labels sorted by turn count', () {
    final segments = [
      for (var i = 0; i < 9; i++) (text: '十四号发言第$i句内容稍长一点用来测试排序', speakerId: 14, personId: null, isUser: false),
      for (var i = 0; i < 15; i++) (text: '四十二号发言$i', speakerId: 42, personId: null, isUser: false),
      for (var i = 0; i < 11; i++) (text: '三十五号发言$i', speakerId: 35, personId: null, isUser: false),
    ];

    final options = extractGiftCardSpeakerOptions(segments: segments, zh: true);
    expect(options.map((o) => o.displayName).toList(), ['嘉宾 1', '嘉宾 2', '嘉宾 3']);
    expect(options.map((o) => o.segmentCount).toList(), [15, 11, 9]);
    expect(options.every((o) => !o.isNamed), isTrue);
    expect(options.first.queryValue, contains('代表原话'));
  });

  testWidgets('showGiftCardOptionsSheet uses compact layout and handles 6 speakers without overflow', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    GiftCardGenerationConfig? picked;
    await tester.pumpWidget(_wrap(Builder(
      builder: (ctx) => Scaffold(
        body: ElevatedButton(
          onPressed: () async {
            picked = await showGiftCardOptionsSheet(
              ctx,
              hasExistingCard: true,
              speakers: const [
                GiftCardSpeakerOption(
                  displayName: '杨晨（Grace）',
                  queryValue: '杨晨（Grace）（漕河泾开发区）',
                  role: '漕河泾开发区出海业务负责人',
                  isNamed: true,
                ),
                GiftCardSpeakerOption(
                  displayName: '凯特琳（Caitlin）',
                  queryValue: '凯特琳（Caitlin）（Cloud Hunt 联合创始人）',
                  role: 'Cloud Hunt 联合创始人',
                  isNamed: true,
                ),
                GiftCardSpeakerOption(
                  displayName: '林薇',
                  queryValue: '林薇（Vera 创始人）',
                  role: 'Vera 创始人',
                  isNamed: true,
                ),
                GiftCardSpeakerOption(
                  displayName: '刘洋',
                  queryValue: '刘洋（聚脑磐石）',
                  role: '聚脑磐石',
                  isNamed: true,
                ),
                GiftCardSpeakerOption(
                  displayName: 'Jill',
                  queryValue: 'Jill（Hyper 3D 负责人）',
                  role: 'Hyper 3D 负责人',
                  isNamed: true,
                ),
                GiftCardSpeakerOption(
                  displayName: '林晨',
                  queryValue: '林晨',
                  sampleQuote: '软件体验才是护城河',
                  segmentCount: 18,
                  isUser: true,
                  isNamed: true,
                ),
              ],
            );
          },
          child: const Text('OPEN'),
        ),
      ),
    )));

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('直接查看已生成的金句卡'), findsOneWidget);
    expect(find.text('自动识别主嘉宾'), findsOneWidget);
    expect(find.text('全场综合'), findsOneWidget);
    expect(find.text('覆盖全部嘉宾'), findsOneWidget);
    // Compact 2-column row: auto and whole-event sit at the same vertical position.
    expect(
      tester.getTopLeft(find.text('自动识别主嘉宾')).dy,
      tester.getTopLeft(find.text('全场综合')).dy,
    );
    expect(find.text('杨晨（Grace）'), findsOneWidget);
    expect(find.text('漕河泾开发区出海业务负责人'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '凯特琳');
    await tester.tap(find.text('深度观点集'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('生成金句卡'));
    await tester.tap(find.text('生成金句卡'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(picked, isNotNull);
    expect(picked!.targetSpeaker, '凯特琳');
    expect(picked!.depth, 'detailed');
    expect(picked!.openExisting, isFalse);
  });
}

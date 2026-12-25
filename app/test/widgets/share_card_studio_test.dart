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

  testWidgets('showGiftCardOptionsSheet lets user pick speaker, custom name, and depth', (tester) async {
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
                  displayName: '发言人 1',
                  queryValue: '发言人 1（代表原话：我们做 AI Agent 平台）',
                  sampleQuote: '我们做 AI Agent 平台',
                  segmentCount: 42,
                ),
                GiftCardSpeakerOption(
                  displayName: '林晨',
                  queryValue: '林晨',
                  sampleQuote: '软件体验才是护城河',
                  segmentCount: 18,
                  isUser: true,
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

    expect(find.text('直接查看已生成的金句卡'), findsOneWidget);
    expect(find.text('全场综合（覆盖全部嘉宾）'), findsOneWidget);
    expect(find.textContaining('发言人 1 · 42句'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '凯特琳');
    await tester.tap(find.text('深度观点集'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('生成金句卡'));
    await tester.tap(find.text('生成金句卡'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.targetSpeaker, '凯特琳');
    expect(picked!.depth, 'detailed');
    expect(picked!.openExisting, isFalse);
  });
}

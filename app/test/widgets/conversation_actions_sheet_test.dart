import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/pages/conversation_detail/widgets/conversation_actions_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_share_sheet.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

void main() {
  Widget buildActionsHost({
    required List<ConversationActionItem> primaryActions,
    List<ConversationActionItem> moreActions = const [],
    String moreLabel = '更多功能',
    ConversationActionItem? destructiveAction,
  }) {
    return MaterialApp(
      theme: buildOmiTheme(brightness: Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const Key('open_sheet'),
              onPressed: () async {
                final result = await showConversationDetailActionsSheet(
                  context: context,
                  primaryActions: primaryActions,
                  moreActions: moreActions,
                  moreLabel: moreLabel,
                  destructiveAction: destructiveAction,
                );
                result?.call();
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildShareHost({
    required String conversationTitle,
    required String metadataText,
    String? visibilityLabel,
    required List<ConversationShareTile> primaryTiles,
    List<ConversationShareRow> secondaryRows = const [],
  }) {
    return MaterialApp(
      theme: buildOmiTheme(brightness: Brightness.light),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const Key('open_share'),
              onPressed: () async {
                final result = await showConversationShareSheet(
                  context: context,
                  title: '分享',
                  conversationTitle: conversationTitle,
                  metadataText: metadataText,
                  visibilityLabel: visibilityLabel,
                  primaryTiles: primaryTiles,
                  secondaryRows: secondaryRows,
                );
                result?.call();
              },
              child: const Text('Share'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('flat menu shows primary actions, expands More toggle, and runs selected callback', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildActionsHost(
        primaryActions: [
          ConversationActionItem(
            title: '收藏对话',
            icon: const Icon(Icons.star_outline_rounded),
            onTap: () => calls.add('star'),
          ),
          ConversationActionItem(
            title: '重命名',
            icon: const Icon(Icons.edit_outlined),
            onTap: () => calls.add('rename'),
          ),
        ],
        moreActions: [
          ConversationActionItem(
            title: '同步到 Wiki',
            icon: const Icon(Icons.menu_book_outlined),
            onTap: () => calls.add('wiki'),
          ),
        ],
        destructiveAction: ConversationActionItem(
          title: '删除',
          destructive: true,
          icon: const Icon(Icons.delete_outline_rounded, color: HmColors.danger),
          onTap: () => calls.add('delete'),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();

    expect(find.text('收藏对话'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('同步到 Wiki'), findsNothing);

    await tester.tap(find.byKey(const Key('conversation_actions_more_toggle')));
    await tester.pumpAndSettle();
    expect(find.text('同步到 Wiki'), findsOneWidget);

    await tester.tap(find.text('同步到 Wiki'));
    await tester.pumpAndSettle();

    expect(find.text('重命名'), findsNothing);
    expect(calls, ['wiki']);
  });

  testWidgets('destructive footer action sits below primary rows and triggers callback', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildActionsHost(
        primaryActions: [
          ConversationActionItem(
            title: '移动到文件夹',
            icon: const Icon(Icons.folder_outlined),
            onTap: () => calls.add('folder'),
          ),
        ],
        destructiveAction: ConversationActionItem(
          title: '删除',
          destructive: true,
          icon: const Icon(Icons.delete_outline_rounded, color: HmColors.danger),
          onTap: () => calls.add('delete'),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('conversation_actions_more_toggle')), findsNothing);
    expect(tester.getCenter(find.text('移动到文件夹')).dy, lessThan(tester.getCenter(find.text('删除')).dy));

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(calls, ['delete']);
  });

  testWidgets('share sheet hugs content and invokes primary tile and secondary copy callbacks', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildShareHost(
        conversationTitle: '唯心与唯物：从日常例子谈到历史人物',
        metadataText: '12月22日 19:24',
        visibilityLabel: '私密',
        primaryTiles: [
          ConversationShareTile(
            title: '分享链接',
            subtitle: '公开访问',
            icon: Icons.link_rounded,
            accentColor: HmColors.primary,
            onTap: () => calls.add('link'),
          ),
          ConversationShareTile(
            title: '纪要卡片',
            subtitle: '生成长图',
            icon: Icons.auto_awesome_mosaic_outlined,
            accentColor: HmColors.methodologyInk,
            onTap: () => calls.add('card'),
          ),
        ],
        secondaryRows: [
          ConversationShareRow(
            title: '复制摘要',
            icon: Icons.content_copy_rounded,
            onTap: () => calls.add('copy_summary'),
          ),
        ],
      ),
    );

    await tester.tap(find.byKey(const Key('open_share')));
    await tester.pumpAndSettle();

    expect(find.text('唯心与唯物：从日常例子谈到历史人物'), findsOneWidget);
    expect(find.text('12月22日 19:24'), findsOneWidget);
    expect(find.text('私密'), findsOneWidget);
    expect(find.text('分享链接'), findsOneWidget);
    expect(find.text('纪要卡片'), findsOneWidget);
    expect(find.text('复制摘要'), findsOneWidget);

    await tester.tap(find.text('纪要卡片'));
    await tester.pumpAndSettle();
    expect(calls, ['card']);

    await tester.tap(find.byKey(const Key('open_share')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制摘要'));
    await tester.pumpAndSettle();
    expect(calls, ['card', 'copy_summary']);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/pages/conversation_detail/widgets/conversation_actions_sheet.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

void main() {
  Widget buildHost({
    required List<ConversationQuickAction> quickActions,
    required List<ConversationActionSection> sections,
    ConversationActionItem? destructiveAction,
    ValueChanged<VoidCallback?>? onResult,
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
                  title: '更多选项',
                  quickActions: quickActions,
                  sections: sections,
                  destructiveAction: destructiveAction,
                );
                onResult?.call(result);
                result?.call();
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('quick action closes sheet and runs selected callback', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildHost(
        quickActions: [
          ConversationQuickAction(
            label: '收藏',
            icon: Icons.star_outline_rounded,
            onTap: () => calls.add('star'),
          ),
          ConversationQuickAction(
            label: '搜索',
            icon: Icons.search_rounded,
            onTap: () => calls.add('search'),
          ),
        ],
        sections: const [],
      ),
    );

    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);

    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();

    expect(find.text('更多选项'), findsNothing);
    expect(calls, ['search']);
  });

  testWidgets('expanded sections collapse and collapsed sections expand with preview', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildHost(
        quickActions: const [],
        sections: [
          ConversationActionSection(
            id: 'summary',
            title: '摘要与处理',
            icon: Icons.auto_awesome_outlined,
            initiallyExpanded: true,
            items: [
              ConversationActionItem(
                title: '摘要模板',
                icon: const Icon(Icons.auto_fix_high_outlined),
                onTap: () => calls.add('template'),
              ),
              ConversationActionItem(
                title: '重新处理对话',
                icon: const Icon(Icons.refresh_rounded),
                onTap: () => calls.add('reprocess'),
              ),
            ],
          ),
          ConversationActionSection(
            id: 'knowledge',
            title: '创作与知识',
            icon: Icons.hub_outlined,
            initiallyExpanded: false,
            items: [
              ConversationActionItem(
                title: '用此模版去工坊创作',
                icon: const Icon(Icons.auto_awesome_outlined),
                onTap: () => calls.add('workshop'),
              ),
              ConversationActionItem(
                title: '同步到 Wiki',
                icon: const Icon(Icons.menu_book_outlined),
                onTap: () => calls.add('wiki'),
              ),
            ],
          ),
        ],
      ),
    );

    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();

    // Expanded section shows its items directly.
    expect(find.text('摘要模板'), findsOneWidget);
    expect(find.text('重新处理对话'), findsOneWidget);

    // Collapsed section hides individual rows and shows a joined preview.
    expect(find.text('用此模版去工坊创作'), findsNothing);
    expect(find.text('同步到 Wiki'), findsNothing);
    expect(find.text('用此模版去工坊创作 · 同步到 Wiki'), findsOneWidget);

    // Collapse the initially expanded section.
    await tester.tap(find.byKey(const Key('conversation_actions_section_summary')));
    await tester.pumpAndSettle();
    expect(find.text('摘要模板'), findsNothing);
    expect(find.text('摘要模板 · 重新处理对话'), findsOneWidget);

    // Expand the initially collapsed section and tap an item.
    await tester.tap(find.byKey(const Key('conversation_actions_section_knowledge')));
    await tester.pumpAndSettle();
    expect(find.text('用此模版去工坊创作'), findsOneWidget);
    expect(find.text('同步到 Wiki'), findsOneWidget);

    await tester.tap(find.text('同步到 Wiki'));
    await tester.pumpAndSettle();
    expect(find.text('更多选项'), findsNothing);
    expect(calls, ['wiki']);
  });

  testWidgets('destructive footer action triggers callback after closing sheet', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      buildHost(
        quickActions: const [],
        sections: [
          ConversationActionSection(
            id: 'organize',
            title: '整理与属性',
            icon: Icons.tune_rounded,
            initiallyExpanded: true,
            items: [
              ConversationActionItem(
                title: '重命名',
                icon: const Icon(Icons.edit_outlined),
                onTap: () => calls.add('rename'),
              ),
            ],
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

    expect(tester.getCenter(find.text('重命名')).dy, lessThan(tester.getCenter(find.text('删除')).dy));

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(find.text('更多选项'), findsNothing);
    expect(calls, ['delete']);
  });
}

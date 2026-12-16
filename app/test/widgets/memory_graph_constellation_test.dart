import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/memories/widgets/memory_graph_page.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/platform/platform_manager.dart';

Future<Map<String, dynamic>> _recordingBackedConstellation() async {
  final nodes = <Map<String, dynamic>>[
    {
      'id': 'hub',
      'label': '核心项目',
      'node_type': 'concept',
      'memory_ids': [],
      'conversation_sources': [
        {
          'conversation_id': 'conv-1',
          'segment_ids': ['seg-1'],
        },
        {
          'conversation_id': 'conv-2',
          'segment_ids': ['seg-2'],
        },
      ],
    },
    for (var i = 0; i < 39; i++)
      {
        'id': 'node-$i',
        'label': '主题$i',
        'node_type': i % 3 == 0 ? 'person' : (i % 3 == 1 ? 'organization' : 'concept'),
        'memory_ids': [],
        'conversation_sources': [
          {
            'conversation_id': 'conv-${(i % 4) + 1}',
            'segment_ids': ['seg-$i'],
          },
        ],
      },
  ];
  final edges = <Map<String, dynamic>>[
    for (var i = 0; i < 8; i++)
      {
        'id': 'edge-$i',
        'source_id': 'hub',
        'target_id': 'node-$i',
        'label': '关联$i',
        'memory_ids': [],
        'conversation_sources': [
          {
            'conversation_id': 'conv-1',
            'segment_ids': ['seg-1'],
          },
        ],
      },
  ];
  return {
    'nodes': nodes,
    'edges': edges,
    'generation_counts': {'completed': 4, 'failed': 0},
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    PlatformManager.initializeForLocalHarness();
  });

  testWidgets('constellation highlights highest-degree node and shows recording count', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MemoryGraphPage(
          constellation: true,
          trackOpenEvent: false,
          loadGraph: _recordingBackedConstellation,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('4 条录音 · 40 个主题'), findsOneWidget);
    expect(find.textContaining('0 条记忆'), findsNothing);

    final canvas = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GraphPainter3D);
    expect(canvas, findsOneWidget);
    final painter = tester.widget<CustomPaint>(canvas).painter as GraphPainter3D;
    expect(painter.constellation, isTrue);
    expect(painter.selectedNodeId, 'hub');
    expect(painter.highlightedNodeIds, contains('hub'));
    expect(painter.highlightedNodeIds.length, greaterThan(1));
  });

  testWidgets('docked constellation keeps HmGlassPill compact and deduplicates node relations', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MemoryGraphPage(
          constellation: true,
          trackOpenEvent: false,
          onToggleDockWiki: () {},
          loadGraph: _recordingBackedConstellation,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pillFinder = find.byKey(const ValueKey('constellation_wiki_button'));
    expect(pillFinder, findsOneWidget);
    final pillContainer = find.descendant(of: pillFinder, matching: find.byType(Container)).first;
    final pillSize = tester.getSize(pillContainer);
    expect(pillSize.height, lessThanOrEqualTo(36));
    expect(pillSize.height, greaterThanOrEqualTo(34));

    // Also verify HmGlassPill directly in AppBar.actions without a surrounding Center does not stretch to 56px.
    final pillWidget = tester.widget<HmGlassPill>(pillFinder);
    expect(pillWidget.height, 34);

    // Selected node card deduplicates relations into one block below the action buttons.
    expect(find.text('关联节点：'), findsNothing);
    expect(find.text('关联0 · 主题0'), findsOneWidget);
    expect(find.text('[[主题0]]'), findsNothing);
    expect(find.text('展开全部 (8)'), findsOneWidget);

    await tester.ensureVisible(find.text('展开全部 (8)'));
    await tester.tap(find.text('展开全部 (8)'));
    await tester.pumpAndSettle();

    expect(find.text('收起'), findsOneWidget);
    expect(find.text('关联7 · 主题7'), findsOneWidget);
  });
}

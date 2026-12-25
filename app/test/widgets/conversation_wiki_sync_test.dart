import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/folder_provider.dart';
import 'package:omi/utils/platform/platform_manager.dart';

const _compiledPage = WikiPageDetail(
  id: 'wiki_ces_test',
  title: 'AI 产品信任边界与人机协作设计方法',
  pageType: 'methodology',
  summary: '按产品阶段与市场条件配置验证与分发。',
  sourceCount: 1,
  version: 1,
  contentMd: '## 判断标准与操作步骤\nAI 出海增长核心要点。',
  keyFacts: [],
  methodologyPoints: [],
  changeNote: '初始建页',
  citations: [],
  linkedNodeIds: [],
  revisions: [],
);

const _secondPage = WikiPageSummary(
  id: 'wiki_aha_creator',
  title: '啊哈 CREATOR',
  pageType: 'entity',
  summary: 'AI 双边达人交易网络。',
  sourceCount: 1,
  version: 1,
);

const _singleSyncResult = WikiConversationSyncResult(
  conversationId: 'conv-wiki-1',
  compiledCount: 1,
  pages: [_compiledPage],
  primaryPage: _compiledPage,
  errors: [],
);

const _multiSyncResult = WikiConversationSyncResult(
  conversationId: 'conv-wiki-1',
  compiledCount: 2,
  pages: [_compiledPage, _secondPage],
  primaryPage: _compiledPage,
  errors: [],
);

ServerConversation _conversation() => ServerConversation(
      id: 'conv-wiki-1',
      createdAt: DateTime(2026, 12, 18, 19, 5),
      structured: Structured('AI 出海、增长与 CES 圆桌交流', '圆桌交流概览', emoji: '🧠'),
      status: ConversationStatus.completed,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final iosVariant = TargetPlatformVariant.only(TargetPlatform.iOS);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
    PlatformManager.initializeForLocalHarness();
  });

  Future<void> pumpDetail(
    WidgetTester tester, {
    required Future<WikiConversationSyncResult> Function(String conversationId) syncConversationToWiki,
  }) async {
    final conversations = ConversationProvider(isSignedIn: () => false);
    final apps = AppProvider();
    final detail = ConversationDetailProvider();
    final folders = FolderProvider(foldersFetcher: () async => []);
    final item = _conversation();
    conversations.conversations = [item];
    conversations.conversationDetailsFetcherOverride = (id) async => item;
    detail.setProviders(apps, conversations);
    detail.setCachedConversation(item);
    addTearDown(detail.dispose);
    addTearDown(conversations.dispose);
    addTearDown(apps.dispose);
    addTearDown(folders.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ConversationDetailProvider>.value(value: detail),
          ChangeNotifierProvider<ConversationProvider>.value(value: conversations),
          ChangeNotifierProvider<AppProvider>.value(value: apps),
          ChangeNotifierProvider<FolderProvider>.value(value: folders),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConversationDetailPage(
            conversation: item,
            syncConversationToWiki: syncConversationToWiki,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> openSyncSheet(WidgetTester tester, {bool settle = true}) async {
    Future<void> advance() async {
      if (settle) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    await tester.tap(find.byKey(const Key('conversation_more')));
    await advance();
    await tester.ensureVisible(find.byKey(const Key('conversation_actions_more_toggle')));
    await advance();
    await tester.tap(find.byKey(const Key('conversation_actions_more_toggle')));
    await advance();
    await tester.ensureVisible(find.byKey(const Key('conversation_action_sync_wiki')));
    await advance();
  }

  testWidgets('shows progress feedback while syncing, shows in-progress state in sheet, and navigates on single page',
      (tester) async {
    final gate = Completer<WikiConversationSyncResult>();
    await pumpDetail(
      tester,
      syncConversationToWiki: (_) => gate.future,
    );

    await openSyncSheet(tester);
    await tester.tap(find.byKey(const Key('conversation_action_sync_wiki')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Progress toast and persistent activity strip both appear immediately.
    expect(find.byKey(const Key('conversation_activity_strip')), findsOneWidget);
    expect(find.text('正在同步到 Wiki，请稍候…'), findsWidgets);

    // Re-opening overflow menu shows in-progress status text and disabled row.
    await openSyncSheet(tester, settle: false);
    expect(find.text('正在同步到 Wiki…'), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);

    // Dismiss sheet so the detail route is current before completion.
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    gate.complete(_singleSyncResult);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('已同步到 Wiki'), findsOneWidget);
    expect(find.byType(WikiPageDetailPage), findsOneWidget);
  }, variant: iosVariant);

  testWidgets('opens synced pages sheet for multi-topic sync and navigates on tap', (tester) async {
    await pumpDetail(
      tester,
      syncConversationToWiki: (_) async => _multiSyncResult,
    );

    await openSyncSheet(tester);
    await tester.tap(find.byKey(const Key('conversation_action_sync_wiki')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('已从本条录音沉淀 2 篇 Wiki 词条'), findsOneWidget);
    expect(find.text('已同步 2 篇 Wiki 词条'), findsOneWidget);
    expect(find.text('啊哈 CREATOR'), findsOneWidget);
    expect(find.text('方法论'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('synced_wiki_page_wiki_ces_test')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(WikiPageDetailPage), findsOneWidget);
  }, variant: iosVariant);

  testWidgets('still shows confirmation toast if completion lands while sheet is open', (tester) async {
    final gate = Completer<WikiConversationSyncResult>();
    await pumpDetail(
      tester,
      syncConversationToWiki: (_) => gate.future,
    );

    await openSyncSheet(tester);
    await tester.tap(find.byKey(const Key('conversation_action_sync_wiki')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Re-open overflow sheet and keep it open when the sync finishes.
    await openSyncSheet(tester, settle: false);
    expect(find.text('进行中'), findsOneWidget);

    gate.complete(_multiSyncResult);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('已从本条录音沉淀 2 篇 Wiki 词条，可在个人 Wiki 查看'), findsOneWidget);
    expect(find.byType(WikiPageDetailPage), findsNothing);
    expect(find.byKey(const Key('conversation_activity_strip')), findsNothing);
  }, variant: iosVariant);

  testWidgets('shows specific info toast on no_wiki_evidence and re-enables sync action', (tester) async {
    await pumpDetail(
      tester,
      syncConversationToWiki: (_) async {
        throw const WikiApiException(statusCode: 404, detail: 'no_wiki_evidence');
      },
    );

    await openSyncSheet(tester);
    await tester.tap(find.byKey(const Key('conversation_action_sync_wiki')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('这条录音暂无足够内容可同步到 Wiki'), findsOneWidget);
    expect(find.byKey(const Key('conversation_activity_strip')), findsNothing);

    // Action is re-enabled and back to default copy.
    await openSyncSheet(tester);
    expect(find.text('同步到 Wiki'), findsOneWidget);
    expect(find.text('进行中'), findsNothing);
  }, variant: iosVariant);
}

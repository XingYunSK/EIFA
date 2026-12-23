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
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_markdown_widget.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_generation.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_template_catalog.dart';
import 'package:omi/pages/conversation_detail/widgets/template_gallery_sheet.dart';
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
}

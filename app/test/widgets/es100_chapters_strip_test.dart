import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_header.dart';
import 'package:omi/pages/conversations/widgets/conversation_list_item.dart';
import 'package:omi/providers/folder_provider.dart';
import 'package:omi/ui/ui.dart';

ServerConversation _chapter(String id, DateTime start, int durationSec, String title) => ServerConversation(
      id: id,
      createdAt: start,
      startedAt: start,
      finishedAt: start.add(Duration(seconds: durationSec)),
      structured: Structured(title, 'Overview'),
      status: ConversationStatus.completed,
      source: ConversationSource.es100,
    );

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferencesUtil.init();
  });

  testWidgets('ES100 chapter pills show titles, fall back to time when empty, and notify tap', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final base = DateTime(2026, 12, 22, 14, 45);
      final c1 = _chapter('c1', base, 819, '达人合作怎么做');
      final c2 = _chapter('c2', base.add(const Duration(minutes: 18)), 1194, '先小规模验证运营');
      final c3 = _chapter('c3', base.add(const Duration(minutes: 40)), 300, '');

      final detail = ConversationDetailProvider();
      final folders = FolderProvider(foldersFetcher: () async => []);
      addTearDown(detail.dispose);
      addTearDown(folders.dispose);
      detail.selectedDate = base;
      detail.setCachedConversation(c2);

      ServerConversation? tapped;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ConversationDetailProvider>.value(value: detail),
            ChangeNotifierProvider<FolderProvider>.value(value: folders),
          ],
          child: MaterialApp(
            theme: buildOmiTheme(brightness: Brightness.light).copyWith(platform: TargetPlatform.iOS),
            locale: const Locale('zh'),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: ConversationDetailHeader(
                  onOpenRecordings: (_) {},
                  es100Chapters: [c1, c2, c3],
                  onSelectEs100Chapter: (c) => tapped = c,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('达人合作怎么做'), findsOneWidget);
      expect(find.text('先小规模验证运营'), findsOneWidget);
      expect(find.text('15:25'), findsOneWidget);
      expect(find.text('1 · 达人合作怎么做'), findsNothing);

      await tester.tap(find.text('达人合作怎么做'));
      await tester.pump();
      expect(tapped?.id, 'c1');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('omiInPlacePageRoute uses zero enter duration and keeps pop duration on iOS', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final route = omiInPlacePageRoute<void>(builder: (_) => const SizedBox.shrink());
      expect(route, isA<CupertinoPageRoute<void>>());
      final transitionRoute = route as TransitionRoute<void>;
      expect(transitionRoute.transitionDuration, Duration.zero);
      expect(transitionRoute.reverseTransitionDuration, greaterThan(Duration.zero));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('compactTimelineSummaryPreview skips leading markdown heading when body follows', () {
    expect(
      compactTimelineSummaryPreview('## 唯心与唯物的分歧\n\n谈话涉及王阳明思想、道家、西方哲学和马克思主义哲学。'),
      '谈话涉及王阳明思想、道家、西方哲学和马克思主义哲学。',
    );
    expect(compactTimelineSummaryPreview('## 仅标题'), '仅标题');
  });
}

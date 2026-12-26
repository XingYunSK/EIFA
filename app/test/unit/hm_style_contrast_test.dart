import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/branding/app_brand.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/pages/chat/widgets/chat_starters.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/omi_tokens.dart';

double _linearize(double channel) =>
    channel <= 0.04045 ? channel / 12.92 : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

double _relativeLuminance(Color c) {
  final r = _linearize(c.r);
  final g = _linearize(c.g);
  final b = _linearize(c.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  tearDown(() {
    OmiColors.active = OmiPalette.light;
  });

  group('HmColors WCAG AA contrast (R1.5)', () {
    for (final entry in [('light', OmiPalette.light), ('dark', OmiPalette.dark)]) {
      test('${entry.$1} palette primary meets >= 4.5:1 on primarySoft, card, and tabBar', () {
        OmiColors.active = entry.$2;

        expect(
          _contrastRatio(HmColors.primary, HmColors.primarySoft),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.$1}: HmColors.primary on HmColors.primarySoft',
        );
        expect(
          _contrastRatio(HmColors.primary, HmColors.card),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.$1}: HmColors.primary on HmColors.card',
        );
        expect(
          _contrastRatio(HmColors.primary, HmColors.tabBar),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.$1}: HmColors.primary on HmColors.tabBar',
        );
        expect(
          _contrastRatio(HmColors.primaryInk, HmColors.primaryFill),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.$1}: HmColors.primaryInk on HmColors.primaryFill',
        );
      });
    }
  });

  group('AppBrand VocMuse defaults (R2.5)', () {
    test('uses the local brand for the app, login and chat across supported locales', () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final strings = await AppLocalizations.delegate.load(locale);
        final name = locale.languageCode == 'zh' ? '生沐' : 'VocMuse';
        expect(strings.appTitle, name, reason: locale.toString());
        expect(strings.signInToBrand(strings.appTitle), contains(name), reason: locale.toString());
        if (locale.languageCode == 'zh') {
          expect(strings.askOmi, '问问生沐');
          expect(strings.aboutOmi, '关于生沐（VocMuse）');
        }
      }
      expect(AppBrand.displayName('Hollamuse ES100'), 'VocMuse ES100');
      expect(AppBrand.displayName('Omi'), 'VocMuse');
    });

    test('exposes VocMuse name, websiteHost, and legal URL defaults', () {
      expect(AppBrand.name, 'VocMuse');
      expect(AppBrand.websiteHost, 'hollamuse.com');
      expect(AppBrand.privacyUrl, const String.fromEnvironment('HOLLAMUSE_PRIVACY_URL'));
      expect(AppBrand.termsUrl, const String.fromEnvironment('HOLLAMUSE_TERMS_URL'));
    });
  });

  group('Dark-mode foreground contrast in HmIconBadge & ChatStarters (R1.5)', () {
    testWidgets('solid HmIconBadge with HmColors.primary in dark mode uses HmColors.primaryInk (>= 4.5:1)',
        (tester) async {
      OmiColors.active = OmiPalette.dark;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: HmIconBadge(
              icon: Icons.phone_iphone_rounded,
              color: HmColors.primary,
              solid: true,
            ),
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.phone_iphone_rounded));
      expect(icon.color, HmColors.primaryInk);
      expect(_contrastRatio(icon.color!, HmColors.primary), greaterThanOrEqualTo(4.5));
    });

    testWidgets('ChatGreeting standalone in dark mode renders accessible foregrounds (>= 4.5:1)', (tester) async {
      OmiColors.active = OmiPalette.dark;
      final now = DateTime.now();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ChatGreeting(
              isConnected: true,
              standalone: true,
              hour: 9,
              name: 'Ada',
              onStarter: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Date badge month uses HmColors.primaryInk on HmColors.primaryFill (>= 4.5:1).
      final monthText = tester.widget<Text>(find.text('${now.month}').first);
      expect(monthText.style?.color, HmColors.primaryInk);
      expect(_contrastRatio(monthText.style!.color!, HmColors.primaryFill), greaterThanOrEqualTo(4.5));

      // Every starter button badge uses high-contrast ink (never low-contrast white on light fill).
      for (final iconData in const [
        Icons.today_rounded,
        Icons.checklist_rounded,
        Icons.manage_search_rounded,
        Icons.groups_rounded,
      ]) {
        final icon = tester.widget<Icon>(find.byIcon(iconData));
        final container = tester.widget<Container>(
          find.ancestor(of: find.byIcon(iconData), matching: find.byType(Container)).first,
        );
        final fill = (container.decoration! as BoxDecoration).color!;
        expect(
          _contrastRatio(icon.color!, fill),
          greaterThanOrEqualTo(4.5),
          reason: 'Starter icon $iconData must meet >= 4.5:1 against $fill',
        );
      }
    });
  });

  group('iOS 18 OLED dark surfaces and card tokens', () {
    test('dark mode uses pure OLED black page surfaces and HmCard uses 18pt radius', () {
      OmiColors.active = OmiPalette.dark;
      expect(HmColors.page, const Color(0xFF000000));
      expect(HmColors.recordingPage, const Color(0xFF000000));
      expect(HmCard.radius, const BorderRadius.all(Radius.circular(18)));
    });
  });
}

import 'package:flutter/material.dart';

/// Shared Minimalist Light Editorial tokens matching `backend/templates/ip_card.html`.
abstract final class IpCardTheme {
  static const Color paperBg = Color(0xFFF8F7F4);
  static const Color cardBg = Color(0xFFFFFFFF);
  static const Color hairline = Color(0xFFE8E5DF);
  static const Color inkPrimary = Color(0xFF141413);
  static const Color inkSecondary = Color(0xFF5C5953);
  static const Color inkMuted = Color(0xFF8A857C);
  static const Color gold = Color(0xFF9A7B3F);
  static const Color goldSoft = Color(0xFFF3EEE2);
  static const Color pillBg = Color(0xFFF1EFEA);
  static const Color warnBg = Color(0xFFFFF6E5);
  static const Color warnInk = Color(0xFF9A5B13);
  static const Color dangerBg = Color(0xFFFDECEC);
  static const Color dangerInk = Color(0xFFA22929);
  static const Color successBg = Color(0xFFEBF5EF);
  static const Color successInk = Color(0xFF216346);
  static const Color ongoingDot = Color(0xFF2E7D5B);
  static const Color pastDot = Color(0xFFB8B2A7);

  static const List<String> serifFallback = <String>[
    'Songti SC',
    'STSong',
    'Noto Serif SC',
    'Georgia',
    'serif',
  ];

  static TextStyle displaySerif({double size = 28, FontWeight weight = FontWeight.w600, Color color = inkPrimary}) =>
      TextStyle(
        fontFamily: 'Georgia',
        fontFamilyFallback: serifFallback,
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.24,
        letterSpacing: -0.2,
      );

  static TextStyle quoteSerif({double size = 18, Color color = inkPrimary}) => TextStyle(
        fontFamily: 'Georgia',
        fontFamilyFallback: serifFallback,
        fontSize: size,
        fontWeight: FontWeight.w500,
        color: color,
        height: 1.5,
      );

  static TextStyle sectionNum() => const TextStyle(
        fontFamily: 'Georgia',
        fontFamilyFallback: serifFallback,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: inkMuted,
        letterSpacing: 1.2,
      );

  static TextStyle sectionTitle() => const TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: inkPrimary,
        letterSpacing: 0.4,
      );

  static TextStyle labelUpper() => const TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: inkMuted,
        letterSpacing: 1.2,
      );

  static TextStyle body({double size = 13.5, Color color = inkSecondary, FontWeight weight = FontWeight.w400}) =>
      TextStyle(
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.5,
      );

  static BoxDecoration bentoCard({double radius = 16, Color color = cardBg}) => BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: hairline, width: 1),
      );

  static String platformLabel(String platform) => switch (platform) {
        'xiaohongshu' => '小红书',
        'douyin' => '抖音',
        'wechat' => '微信',
        'x' => 'X',
        'jike' => '即刻',
        'github' => 'GitHub',
        'website' => '主页',
        'email' => '邮箱',
        _ => '链接',
      };

  static String angleLabel(String angle) => switch (angle) {
        'counter_intuitive' => '反共识',
        'case_study' => '真实案例',
        'pain_point' => '痛点洞察',
        'playbook' => '实战心法',
        'emotion_story' => '经历感悟',
        _ => '观点',
      };

  static String visibilityLabel(String visibility) => switch (visibility) {
        'public' => '公开',
        'circle' => '仅扫码',
        _ => '隐藏',
      };

  static String nextVisibility(String current) => switch (current) {
        'public' => 'circle',
        'circle' => 'private',
        _ => 'public',
      };

  static String riskLabel(String flag) => switch (flag) {
        'never_mention_hit' => '命中黑名单',
        'pii_detected' => '含敏感信息',
        'exact_amount' => '含具体金额',
        'meta_summary_tone' => '偏纪要口吻',
        _ => '需复核',
      };
}

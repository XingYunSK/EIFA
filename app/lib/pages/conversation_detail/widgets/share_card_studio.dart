import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_template_catalog.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/share_sheet.dart';

/// Card layout options supported by [ShareCardStudioPage].
enum ShareCardLayout {
  giftQuote,
  consensus,
  carousel,
  longSummary;

  String label({required bool zh}) => switch (this) {
        ShareCardLayout.giftQuote => zh ? '伴手礼金句卡' : 'Gift quote',
        ShareCardLayout.consensus => zh ? '商务共识卡' : 'Consensus',
        ShareCardLayout.carousel => zh ? '多图滑卡' : 'Carousel',
        ShareCardLayout.longSummary => zh ? '精美纪要长图' : 'Long note',
      };
}

/// Visual theme palettes supported by [ShareCardStudioPage].
enum ShareCardThemeStyle {
  paper,
  midnight,
  minimal,
  film;

  String label({required bool zh}) => switch (this) {
        ShareCardThemeStyle.paper => zh ? '纸感书摘' : 'Paper',
        ShareCardThemeStyle.midnight => zh ? '暗夜杂志' : 'Midnight',
        ShareCardThemeStyle.minimal => zh ? '极简纯白' : 'Minimal',
        ShareCardThemeStyle.film => zh ? '微醺胶片' : 'Film',
      };

  ShareCardPalette get palette => switch (this) {
        ShareCardThemeStyle.paper => const ShareCardPalette(
            background: Color(0xFFFAF8F4),
            surface: Color(0xFFF2EFE8),
            text: Color(0xFF1F1D1A),
            muted: Color(0xFF6B645B),
            subtle: Color(0xFF9C948A),
            accent: Color(0xFFB45309),
            line: Color(0xFFE5DFD5),
            swatch: Color(0xFFF0E8DA),
          ),
        ShareCardThemeStyle.midnight => const ShareCardPalette(
            background: Color(0xFF121316),
            surface: Color(0xFF1C1E24),
            text: Color(0xFFF4F1EA),
            muted: Color(0xFFB5B0A8),
            subtle: Color(0xFF7D7972),
            accent: Color(0xFFF59E0B),
            line: Color(0xFF2B2E36),
            swatch: Color(0xFF1B1D22),
          ),
        ShareCardThemeStyle.minimal => const ShareCardPalette(
            background: Color(0xFFFFFFFF),
            surface: Color(0xFFF5F7FB),
            text: Color(0xFF111827),
            muted: Color(0xFF4B5563),
            subtle: Color(0xFF9CA3AF),
            accent: Color(0xFF4F46E5),
            line: Color(0xFFE5E7EB),
            swatch: Color(0xFFFFFFFF),
          ),
        ShareCardThemeStyle.film => const ShareCardPalette(
            background: Color(0xFF1E2A26),
            surface: Color(0xFF263530),
            text: Color(0xFFF3EFE6),
            muted: Color(0xFFB9C4BE),
            subtle: Color(0xFF83938B),
            accent: Color(0xFFD9A066),
            line: Color(0xFF34463F),
            swatch: Color(0xFF23352F),
          ),
      };
}

class ShareCardPalette {
  const ShareCardPalette({
    required this.background,
    required this.surface,
    required this.text,
    required this.muted,
    required this.subtle,
    required this.accent,
    required this.line,
    required this.swatch,
  });

  final Color background;
  final Color surface;
  final Color text;
  final Color muted;
  final Color subtle;
  final Color accent;
  final Color line;
  final Color swatch;
}

/// Ideal default share layout for a given summary template id.
ShareCardLayout defaultShareCardLayoutForTemplate(String? templateId) => switch (templateId) {
      'omi-summary-guest-quote' => ShareCardLayout.giftQuote,
      'omi-summary-key-insights' => ShareCardLayout.giftQuote,
      'omi-summary-deal-consensus' => ShareCardLayout.consensus,
      'omi-summary-creator-post' => ShareCardLayout.carousel,
      'omi-summary-dinner-highlights' => ShareCardLayout.carousel,
      'omi-summary-event-card' => ShareCardLayout.carousel,
      _ => ShareCardLayout.longSummary,
    };

/// One editable insight or task item rendered on a share card.
class ShareCardItem {
  ShareCardItem({
    this.title = '',
    required this.body,
    this.isTask = false,
    this.visible = true,
  });

  String title;
  String body;
  bool isTask;
  bool visible;

  ShareCardItem copyWith({String? title, String? body, bool? isTask, bool? visible}) {
    return ShareCardItem(
      title: title ?? this.title,
      body: body ?? this.body,
      isTask: isTask ?? this.isTask,
      visible: visible ?? this.visible,
    );
  }
}

enum ShareCardBlockKind { heading, subheading, quote, bullet, subBullet, task, paragraph }

class ShareCardLongBlock {
  const ShareCardLongBlock({required this.kind, required this.text, this.lead = ''});

  final ShareCardBlockKind kind;
  final String text;
  final String lead;
}

/// Structured representation parsed from summary Markdown for editorial card rendering.
class ShareCardContent {
  ShareCardContent({
    required this.title,
    this.guestName = '',
    this.guestRole = '',
    this.topic = '',
    this.heroQuote = '',
    List<ShareCardItem>? items,
    List<String>? tags,
    this.dateText = '',
    this.locationText = '',
    this.giverName = '',
    this.rawMarkdown = '',
    this.templateId,
    List<ShareCardLongBlock>? longBlocks,
  })  : items = items ?? [],
        tags = tags ?? [],
        longBlocks = longBlocks ?? [];

  String title;
  String guestName;
  String guestRole;
  String topic;
  String heroQuote;
  List<ShareCardItem> items;
  List<String> tags;
  String dateText;
  String locationText;
  String giverName;
  String rawMarkdown;
  String? templateId;
  final List<ShareCardLongBlock> longBlocks;

  List<ShareCardItem> get visibleItems => items.where((item) => item.visible).toList();

  static final RegExp _headingRe = RegExp(r'^(#{1,4})\s+(.+)$');
  static final RegExp _bulletRe = RegExp(r'^(\s*)(?:[-*+]|\d+\.)\s+(.+)$');
  static final RegExp _taskRe = RegExp(r'^\[([ xX])\]\s+(.+)$');
  static final RegExp _boldPrefixRe = RegExp(r'^\*\*(.+?)\*\*\s*[:：]\s*(.*)$');
  static final RegExp _tagRe = RegExp(r'#([^\s#，。,；;、]+)');
  static final RegExp _metaLineRe = RegExp(r'^(嘉宾|身份|角色|主题|合作方|封面标题|场景|Guest|Role|Topic)\s*[:：]\s*(.+)$');

  static String _stripInlineMarkdown(String input) {
    var out = input.trim();
    out = out.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!);
    out = out.replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!);
    out = out.replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!);
    out = out.replaceAllMapped(RegExp(r'\*(?!\s)(.+?)(?<!\s)\*'), (m) => m.group(1)!);
    out = out.replaceAll('**', '');
    out = out.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m.group(1)!);
    return out.trim();
  }

  static bool _isPlaceholderSpeaker(String value) {
    final v = value.trim().toLowerCase();
    return v.isEmpty ||
        v.startsWith('spk_') ||
        RegExp(r'^speaker[\s_]*\d+$').hasMatch(v) ||
        v.startsWith('发言人');
  }

  static bool _isInternalSection(String heading) {
    final h = heading.trim();
    return h.contains('后续互动') || h.contains('发布准备') || h.contains('互动建议');
  }

  static bool _isQuoteSection(String heading) {
    final h = heading.trim().toLowerCase();
    return h.contains('金句') || h.contains('引语') || h.contains('quote');
  }

  static bool _isTagSection(String heading) {
    final h = heading.trim().toLowerCase();
    return h.contains('关键词') || h.contains('标签') || h.contains('keyword') || h.contains('tag');
  }

  /// Parses any summary Markdown (social template or regular note) into clean structured data.
  factory ShareCardContent.fromMarkdown({
    required String conversationTitle,
    required String markdown,
    String? templateId,
    String defaultGuestName = '',
    String dateText = '',
    String locationText = '',
    String giverName = '',
  }) {
    final normalized = markdown.replaceAll('\r\n', '\n').trim();
    final lines = normalized.split('\n');

    var guestName = defaultGuestName.trim();
    var guestRole = '';
    var topic = '';
    var coverTitle = '';
    var heroQuote = '';
    final items = <ShareCardItem>[];
    final tags = <String>[];
    final longBlocks = <ShareCardLongBlock>[];
    final fallbackQuotes = <String>[];
    final fallbackParagraphs = <String>[];

    var currentSection = '';
    final hideInternalTasks = templateId == kGuestQuoteTemplateId || templateId == 'omi-summary-creator-post';

    for (final rawLine in lines) {
      final trimmedRight = rawLine.replaceFirst(RegExp(r'\s+$'), '');
      final trimmed = trimmedRight.trim();
      if (trimmed.isEmpty) continue;
      if (RegExp(r'^[-*_]{3,}$').hasMatch(trimmed)) continue;

      final headingMatch = _headingRe.firstMatch(trimmed);
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final headingText = _stripInlineMarkdown(headingMatch.group(2)!);
        currentSection = headingText;
        longBlocks.add(ShareCardLongBlock(
          kind: level <= 2 ? ShareCardBlockKind.heading : ShareCardBlockKind.subheading,
          text: headingText,
        ));
        continue;
      }

      if (trimmed.startsWith('>')) {
        final quoteLine = _stripInlineMarkdown(trimmed.replaceFirst(RegExp(r'^>+\s*'), ''));
        if (quoteLine.isEmpty) continue;
        final metaMatch = _metaLineRe.firstMatch(quoteLine);
        if (metaMatch != null && currentSection.isEmpty) {
          final key = metaMatch.group(1)!;
          final val = metaMatch.group(2)!.trim();
          if (key == '嘉宾' || key == 'Guest' || key == '合作方') {
            if (!_isPlaceholderSpeaker(val)) {
              guestName = val;
            }
          } else if (key == '身份' || key == '角色' || key == 'Role') {
            guestRole = val;
          } else if (key == '封面标题') {
            coverTitle = val;
          } else if (key == '主题' || key == 'Topic' || key == '场景') {
            topic = val;
          }
          longBlocks.add(ShareCardLongBlock(kind: ShareCardBlockKind.quote, lead: key, text: val));
          continue;
        }
        if (_isQuoteSection(currentSection) && heroQuote.isEmpty) {
          heroQuote = quoteLine;
        } else {
          fallbackQuotes.add(quoteLine);
        }
        longBlocks.add(ShareCardLongBlock(kind: ShareCardBlockKind.quote, text: quoteLine));
        continue;
      }

      final bulletMatch = _bulletRe.firstMatch(rawLine);
      if (bulletMatch != null) {
        final indent = bulletMatch.group(1)!.length;
        final rawBody = bulletMatch.group(2)!.trim();
        final taskMatch = _taskRe.firstMatch(rawBody);
        if (taskMatch != null) {
          final taskBody = _stripInlineMarkdown(taskMatch.group(2)!);
          longBlocks.add(ShareCardLongBlock(kind: ShareCardBlockKind.task, text: taskBody));
          items.add(ShareCardItem(
            body: taskBody,
            isTask: true,
            visible: !(hideInternalTasks || _isInternalSection(currentSection)),
          ));
          continue;
        }

        final boldMatch = _boldPrefixRe.firstMatch(rawBody);
        if (boldMatch != null) {
          final lead = _stripInlineMarkdown(boldMatch.group(1)!);
          final body = _stripInlineMarkdown(boldMatch.group(2)!);
          longBlocks.add(ShareCardLongBlock(
            kind: indent >= 2 ? ShareCardBlockKind.subBullet : ShareCardBlockKind.bullet,
            lead: lead,
            text: body,
          ));
          if (indent < 2 && !_isInternalSection(currentSection) && !_isTagSection(currentSection)) {
            items.add(ShareCardItem(title: lead, body: body));
          }
        } else {
          final cleaned = _stripInlineMarkdown(rawBody);
          if (cleaned.isEmpty) continue;
          longBlocks.add(ShareCardLongBlock(
            kind: indent >= 2 ? ShareCardBlockKind.subBullet : ShareCardBlockKind.bullet,
            text: cleaned,
          ));
          if (_isTagSection(currentSection)) {
            for (final m in _tagRe.allMatches(cleaned)) {
              final t = m.group(1)!;
              if (!tags.contains(t)) tags.add(t);
            }
          } else if (indent < 2 && !_isInternalSection(currentSection)) {
            items.add(ShareCardItem(body: cleaned));
          }
        }
        continue;
      }

      final cleanLine = _stripInlineMarkdown(trimmed);
      if (cleanLine.isEmpty) continue;
      final foundTags = _tagRe.allMatches(cleanLine).map((m) => m.group(1)!).toList();
      if (_isTagSection(currentSection) || (foundTags.length >= 2 && cleanLine.startsWith('#'))) {
        for (final t in foundTags) {
          if (!tags.contains(t)) tags.add(t);
        }
        continue;
      }

      if (_isQuoteSection(currentSection) && heroQuote.isEmpty) {
        heroQuote = cleanLine;
      } else {
        fallbackParagraphs.add(cleanLine);
      }
      longBlocks.add(ShareCardLongBlock(kind: ShareCardBlockKind.paragraph, text: cleanLine));
    }

    if (heroQuote.isEmpty) {
      if (fallbackQuotes.isNotEmpty) {
        heroQuote = fallbackQuotes.first;
      } else if (items.isNotEmpty && items.first.body.length <= 100 && !items.first.isTask) {
        heroQuote = items.first.body;
      } else if (fallbackParagraphs.isNotEmpty) {
        final first = fallbackParagraphs.first;
        heroQuote = first.length > 90 ? '${first.substring(0, 88)}…' : first;
      } else {
        heroQuote = conversationTitle.trim();
      }
    }

    final resolvedTitle = coverTitle.isNotEmpty
        ? coverTitle
        : (conversationTitle.trim().isNotEmpty ? conversationTitle.trim() : (topic.isNotEmpty ? topic : AppBrand.name));

    return ShareCardContent(
      title: resolvedTitle,
      guestName: guestName,
      guestRole: guestRole,
      topic: topic,
      heroQuote: heroQuote,
      items: items,
      tags: tags.take(5).toList(),
      dateText: dateText,
      locationText: locationText,
      giverName: giverName,
      rawMarkdown: normalized,
      templateId: templateId,
      longBlocks: longBlocks,
    );
  }
}

/// Pure display widget for rendering a single share card canvas at logical width 375.
class ShareCardCanvas extends StatelessWidget {
  const ShareCardCanvas({
    super.key,
    required this.content,
    required this.layout,
    required this.themeStyle,
    this.slideIndex = 0,
    this.totalSlides = 1,
    this.showDateAndLocation = true,
    this.showGiver = true,
    this.showWatermark = true,
    this.zh = true,
  });

  final ShareCardContent content;
  final ShareCardLayout layout;
  final ShareCardThemeStyle themeStyle;
  final int slideIndex;
  final int totalSlides;
  final bool showDateAndLocation;
  final bool showGiver;
  final bool showWatermark;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final p = themeStyle.palette;
    return Container(
      width: 375,
      decoration: BoxDecoration(
        color: p.background,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: themeStyle == ShareCardThemeStyle.minimal ? p.line : Colors.transparent,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (themeStyle == ShareCardThemeStyle.minimal)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [p.accent, const Color(0xFF0EA5E9)],
                  ),
                ),
              ),
            ),
          if (themeStyle == ShareCardThemeStyle.midnight || themeStyle == ShareCardThemeStyle.film)
            Positioned(
              top: -48,
              right: -32,
              child: Container(
                width: 168,
                height: 168,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      p.accent.withValues(alpha: 0.16),
                      p.accent.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 26, 26, 22),
            child: switch (layout) {
              ShareCardLayout.giftQuote => _buildGiftQuoteBody(p),
              ShareCardLayout.consensus => _buildConsensusBody(p),
              ShareCardLayout.carousel => _buildCarouselSlideBody(p),
              ShareCardLayout.longSummary => _buildLongSummaryBody(p),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildEyebrow(ShareCardPalette p, String label) {
    final parts = <String>[];
    if (showDateAndLocation && content.dateText.isNotEmpty) parts.add(content.dateText);
    if (showDateAndLocation && content.locationText.isNotEmpty) parts.add(content.locationText);
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            parts.isNotEmpty ? parts.join(' · ') : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, letterSpacing: 0.4, color: p.subtle, fontWeight: FontWeight.w500),
          ),
        ),
        if (layout == ShareCardLayout.carousel && totalSlides > 1)
          Text(
            '${slideIndex + 1} / $totalSlides',
            style: TextStyle(fontSize: 11, color: p.subtle, fontWeight: FontWeight.w600),
          ),
      ],
    );
  }

  Widget _buildGiftQuoteBody(ShareCardPalette p) {
    final guestDisplay = content.guestName.isNotEmpty ? content.guestName : (zh ? '今日嘉宾' : 'Guest');
    final shownItems = content.visibleItems.where((i) => !i.isTask).take(4).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildEyebrow(p, zh ? '今日对谈金句卡' : 'Conversation Quote Card'),
        const SizedBox(height: 16),
        Row(
          children: [
            Flexible(
              child: Text(
                zh ? '与 $guestDisplay 的一次对谈' : 'A talk with $guestDisplay',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text),
              ),
            ),
            if (content.guestRole.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    content.guestRole,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: p.muted, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Text(
          '“',
          style: TextStyle(
            fontSize: 48,
            height: 0.72,
            color: p.accent.withValues(alpha: 0.45),
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          content.heroQuote,
          style: TextStyle(
            fontSize: 21,
            height: 1.48,
            fontWeight: FontWeight.w600,
            color: p.text,
            letterSpacing: 0.2,
          ),
        ),
        if (shownItems.isNotEmpty) ...[
          const SizedBox(height: 20),
          Container(height: 1, color: p.line),
          const SizedBox(height: 16),
          for (var i = 0; i < shownItems.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(
                    width: 4,
                    height: 14,
                    decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (shownItems[i].title.isNotEmpty)
                        Text(
                          shownItems[i].title,
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text, height: 1.35),
                        ),
                      if (shownItems[i].body.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.only(top: shownItems[i].title.isNotEmpty ? 2 : 0),
                          child: Text(
                            shownItems[i].body,
                            style: TextStyle(fontSize: 12.5, color: p.muted, height: 1.5),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
        if (content.tags.isNotEmpty) ...[
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final tag in content.tags.take(3))
                Text(
                  '#$tag',
                  style: TextStyle(fontSize: 11.5, color: p.accent, fontWeight: FontWeight.w500),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        _buildFooter(p, giftMode: true),
      ],
    );
  }

  Widget _buildConsensusBody(ShareCardPalette p) {
    final consensusItems = content.visibleItems.where((i) => !i.isTask).take(4).toList();
    final taskItems = content.visibleItems.where((i) => i.isTask).take(4).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildEyebrow(p, zh ? '商务共识一页纸' : 'Consensus Brief'),
        const SizedBox(height: 14),
        Text(
          content.title,
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.32, color: p.text),
        ),
        if (content.guestName.isNotEmpty || content.topic.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            [
              if (content.guestName.isNotEmpty) (zh ? '合作方：${content.guestName}' : content.guestName),
              if (content.topic.isNotEmpty) content.topic,
            ].join(' · '),
            style: TextStyle(fontSize: 12, color: p.muted),
          ),
        ],
        const SizedBox(height: 16),
        Container(height: 1, color: p.line),
        if (consensusItems.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            zh ? '核心共识' : 'KEY CONSENSUS',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.0, color: p.accent),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < consensusItems.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '0${i + 1}',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (consensusItems[i].title.isNotEmpty)
                          Text(
                            consensusItems[i].title,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.text),
                          ),
                        if (consensusItems[i].body.isNotEmpty)
                          Padding(
                            padding: EdgeInsets.only(top: consensusItems[i].title.isNotEmpty ? 2 : 0),
                            child: Text(
                              consensusItems[i].body,
                              style: TextStyle(fontSize: 12, color: p.muted, height: 1.45),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
        if (taskItems.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            zh ? '下一步承诺' : 'NEXT STEPS',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.0, color: p.accent),
          ),
          const SizedBox(height: 8),
          for (final task in taskItems)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(Icons.check_box_outline_blank_rounded, size: 15, color: p.accent),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      task.body,
                      style: TextStyle(fontSize: 12.5, color: p.text, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 16),
        _buildFooter(p, giftMode: false),
      ],
    );
  }

  Widget _buildCarouselSlideBody(ShareCardPalette p) {
    final slideItems = content.visibleItems.where((i) => !i.isTask).toList();
    final isCover = slideIndex == 0;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 418),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildEyebrow(p, zh ? '精选观点卡' : 'Highlight Slide'),
              const SizedBox(height: 28),
              if (isCover) ...[
                if (content.topic.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(999)),
                    child: Text(
                      content.topic,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.accent, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                Text(
                  content.title,
                  style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, height: 1.3, color: p.text),
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border(left: BorderSide(color: p.accent, width: 3)),
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                  ),
                  child: Text(
                    content.heroQuote,
                    style: TextStyle(fontSize: 14.5, height: 1.55, color: p.muted, fontWeight: FontWeight.w500),
                  ),
                ),
                if (content.tags.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final tag in content.tags.take(4))
                        Text('#$tag', style: TextStyle(fontSize: 12, color: p.accent, fontWeight: FontWeight.w500)),
                    ],
                  ),
                ],
              ] else ...[
                Builder(builder: (_) {
                  final item = slideItems[(slideIndex - 1).clamp(0, slideItems.length - 1)];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '0$slideIndex',
                        style: TextStyle(
                          fontSize: 38,
                          fontWeight: FontWeight.w800,
                          color: p.accent.withValues(alpha: 0.35),
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (item.title.isNotEmpty) ...[
                        Text(
                          item.title,
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.32, color: p.text),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Text(
                        item.body.isNotEmpty ? item.body : item.title,
                        style: TextStyle(fontSize: 15.5, height: 1.7, color: p.muted),
                      ),
                    ],
                  );
                }),
              ],
            ],
          ),
          const SizedBox(height: 28),
          _buildFooter(p, giftMode: false),
        ],
      ),
    );
  }

  Widget _buildLongSummaryBody(ShareCardPalette p) {
    final blocks = content.longBlocks;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildEyebrow(p, zh ? 'AI 纪要' : 'AI Notes'),
        const SizedBox(height: 12),
        Text(
          content.title,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.3, color: p.text),
        ),
        const SizedBox(height: 14),
        Container(height: 1, color: p.line),
        const SizedBox(height: 14),
        if (blocks.isEmpty)
          Text(
            content.rawMarkdown,
            style: TextStyle(fontSize: 13.5, height: 1.6, color: p.text),
          )
        else
          for (final block in blocks.take(40)) _buildLongBlock(p, block),
        const SizedBox(height: 18),
        _buildFooter(p, giftMode: false),
      ],
    );
  }

  Widget _buildLongBlock(ShareCardPalette p, ShareCardLongBlock block) {
    switch (block.kind) {
      case ShareCardBlockKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(
            block.text,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text, height: 1.35),
          ),
        );
      case ShareCardBlockKind.subheading:
        return Padding(
          padding: const EdgeInsets.only(top: 9, bottom: 4),
          child: Text(
            block.text,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.accent, height: 1.35),
          ),
        );
      case ShareCardBlockKind.quote:
        return Container(
          margin: const EdgeInsets.only(bottom: 7),
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border(left: BorderSide(color: p.accent, width: 2.5)),
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(6)),
          ),
          child: Text(
            block.lead.isNotEmpty ? '${block.lead}：${block.text}' : block.text,
            style: TextStyle(fontSize: 12.5, color: p.muted, height: 1.48),
          ),
        );
      case ShareCardBlockKind.bullet:
      case ShareCardBlockKind.subBullet:
        final isSub = block.kind == ShareCardBlockKind.subBullet;
        return Padding(
          padding: EdgeInsets.only(left: isSub ? 16 : 0, bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  isSub ? '◦ ' : '• ',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.accent),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 13, height: 1.52, color: p.text),
                    children: [
                      if (block.lead.isNotEmpty)
                        TextSpan(text: '${block.lead}：', style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(
                        text: block.text,
                        style: TextStyle(color: block.lead.isNotEmpty ? p.muted : p.text),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      case ShareCardBlockKind.task:
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.check_box_outline_blank_rounded, size: 14, color: p.accent),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(block.text, style: TextStyle(fontSize: 12.8, height: 1.48, color: p.text)),
              ),
            ],
          ),
        );
      case ShareCardBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Text(block.text, style: TextStyle(fontSize: 13, height: 1.55, color: p.muted)),
        );
    }
  }

  Widget _buildFooter(ShareCardPalette p, {required bool giftMode}) {
    if (!showGiver && !showWatermark) return const SizedBox.shrink();
    final giverText = content.giverName.isNotEmpty
        ? (giftMode
            ? (zh ? '由 ${content.giverName} 整理赠予' : 'Curated for you by ${content.giverName}')
            : (zh ? '整理自 ${content.giverName}' : 'By ${content.giverName}'))
        : (giftMode ? (zh ? '整理赠予' : 'Shared with care') : '');
    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.line, width: 0.7)),
      ),
      child: Row(
        children: [
          if (showGiver && giverText.isNotEmpty)
            Expanded(
              child: Text(
                giverText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: p.subtle),
              ),
            )
          else
            const Spacer(),
          if (showWatermark)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.accent.withValues(alpha: 0.16),
                  ),
                  child: Icon(Icons.auto_awesome_rounded, size: 8.5, color: p.accent),
                ),
                const SizedBox(width: 5),
                Text(
                  zh ? '${AppBrand.name} · AI 对谈录' : '${AppBrand.name} · AI Notes',
                  style: TextStyle(fontSize: 10.5, letterSpacing: 0.3, fontWeight: FontWeight.w600, color: p.subtle),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Speaker candidate surfaced in [showGiftCardOptionsSheet].
class GiftCardSpeakerOption {
  const GiftCardSpeakerOption({
    required this.displayName,
    required this.queryValue,
    this.role = '',
    this.sampleQuote = '',
    this.segmentCount = 0,
    this.isUser = false,
    this.isNamed = false,
  });

  final String displayName;
  final String queryValue;
  final String role;
  final String sampleQuote;
  final int segmentCount;
  final bool isUser;
  final bool isNamed;
}

class _SpeakerCandidate {
  _SpeakerCandidate({
    required this.displayName,
    this.role = '',
    this.sampleQuote = '',
    this.count = 0,
    this.chars = 0,
    this.isUser = false,
    this.isNamed = false,
    this.tier = 1,
  });

  String displayName;
  String role;
  String sampleQuote;
  int count;
  int chars;
  bool isUser;
  bool isNamed;
  int tier; // 0 = voiceprint/owner, 1 = summary, 2 = self-intro
}

const Set<String> _kInvalidExactNames = {
  '未知',
  '未提及',
  '匿名',
  '全体',
  '所有人',
  '嘉宾',
  '主持人',
  '发言人',
  '主讲人',
  '参会人',
  '姓名未能确认',
  '未确认',
  'unknown',
  'anonymous',
  'all',
  'guest',
  'host',
  'speaker',
};

const List<String> _kInvalidHeadingSubstrings = [
  '核心',
  '总结',
  '议题',
  '风险',
  '行动',
  '背景',
  '结论',
  '趋势',
  '方法',
  '渠道',
  '产品',
  '市场',
  '建议',
  '问题',
  '案例',
  '阶段',
  '亮点',
  '概览',
  '分歧',
  '共识',
  '展望',
  '策略',
  '规划',
  '决策',
  '要点',
  '金句',
  '关键词',
  '互动',
  '目录',
];

const Set<String> _kSelfIntroStoplist = {
  '什么',
  '大家',
  '这个',
  '那个',
  '你们',
  '我们',
  '觉得',
  '说',
  '做',
  '从',
  '想',
  '来',
  '因为',
  '比较',
  '非常',
  '真的',
  '一个',
  '刚才',
  '之前',
  '今天',
  '昨天',
  '自己',
  '专门',
  '负责',
  '代表',
  '主要',
  '特别',
  '肯定',
  '完全',
  '希望',
  '建议',
  '感觉',
  '认为',
  '看到',
  '听到',
  '发现',
  '需要',
  '准备',
  '打算',
  '已经',
  '正在',
  '可以',
  '应该',
  '必须',
  '不能',
  '没有',
  '不是',
  '有点',
  '就是',
  '也是',
  '都是',
  '还是',
};

String _normalizePersonKey(String name) {
  var cleaned = name.trim();
  cleaned = cleaned.replaceAll(RegExp(r'（[^）]*）|\([^)]*\)'), '');
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), '');
  return cleaned.toLowerCase();
}

bool _isInvalidPersonName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed.length > 24) return true;
  final lower = trimmed.toLowerCase();
  if (_kInvalidExactNames.contains(trimmed) || _kInvalidExactNames.contains(lower)) return true;
  if (lower.startsWith('spk_') || RegExp(r'^speaker[\s_]*\d+$').hasMatch(lower)) return true;
  if (trimmed.startsWith('发言人')) return true;
  if (trimmed.contains('姓名未能确认') || trimmed.contains('未确认')) return true;
  for (final word in _kInvalidHeadingSubstrings) {
    if (trimmed.contains(word)) return true;
  }
  return false;
}

String _stripSimpleMarkdown(String input) {
  var out = input.trim();
  out = out.replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m.group(1)!);
  out = out.replaceAllMapped(RegExp(r'__(.+?)__'), (m) => m.group(1)!);
  out = out.replaceAll('**', '');
  return out.trim();
}

List<String> _splitParticipants(String raw) {
  final parts = <String>[];
  final buffer = StringBuffer();
  var depth = 0;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '（' || ch == '(') {
      depth++;
      buffer.write(ch);
    } else if ((ch == '）' || ch == ')') && depth > 0) {
      depth--;
      buffer.write(ch);
    } else if (depth == 0 && (ch == '；' || ch == ';' || ch == '、')) {
      final item = buffer.toString().trim();
      if (item.isNotEmpty) parts.add(item);
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  final tail = buffer.toString().trim();
  if (tail.isNotEmpty) parts.add(tail);
  return parts;
}

({String displayName, String baseName, String role})? _parseParticipantToken(String raw) {
  var text = _stripSimpleMarkdown(raw)
      .replaceAll(RegExp(r'[（(](?:姓名)?未(?:能)?确认[）)]'), '')
      .trim();
  if (text.isEmpty) return null;

  var base = text;
  var parenContent = '';
  final parenMatch = RegExp(r'^(.+?)[（(]([^）)]+)[）)]\s*$').firstMatch(text);
  if (parenMatch != null) {
    base = parenMatch.group(1)!.trim();
    parenContent = parenMatch.group(2)!.trim();
  }
  if (_isInvalidPersonName(base)) return null;

  var displayName = base;
  var role = '';
  if (parenContent.isNotEmpty) {
    final aliasRoleMatch = RegExp(r'^([A-Za-z][A-Za-z0-9.\-]{0,14})\s*[，,·/／]\s*(.+)$').firstMatch(parenContent);
    if (aliasRoleMatch != null) {
      final alias = aliasRoleMatch.group(1)!.trim();
      role = aliasRoleMatch.group(2)!.trim();
      displayName = '$base（$alias）';
    } else if (RegExp(r'^[A-Za-z][A-Za-z0-9.\-]{0,14}$').hasMatch(parenContent)) {
      displayName = '$base（$parenContent）';
    } else {
      role = parenContent;
    }
  }
  return (displayName: displayName, baseName: base, role: role);
}

final RegExp _metaParticipantRe = RegExp(
  r'^\s*>?\s*(嘉宾|主持人|主讲人|参会人|对谈人|访谈对象|Guest|Host|Speakers?)\s*[:：]\s*(.+)$',
  caseSensitive: false,
);
final RegExp _metaRoleRe = RegExp(r'^\s*>?\s*(身份|角色|Role)\s*[:：]\s*(.+)$', caseSensitive: false);
final RegExp _selfIntroCallRe = RegExp(
  r'我叫\s*([\u4e00-\u9fa5]{2,3}|[A-Z][a-z]{2,14})(?=[，,。！!\s、]|大家|来自|是|在|$)',
);
final RegExp _selfIntroGreetingRe = RegExp(
  r'(?:大家好|哈喽|你好|各位|欢迎)[^。！？!?]{0,16}?我是\s*([\u4e00-\u9fa5]{2,4}|[A-Z][a-z]{2,14})(?=[，,。！!\s、]|来自|是|在|的)',
);
final RegExp _selfIntroRoleRe = RegExp(
  r'我是\s*([\u4e00-\u9fa5]{2,4}|[A-Z][a-z]{2,14})(?=[，,。]?(?:来自|的联合|创始人|的负责人))',
);

/// Extracts deduplicated speaker candidates using voiceprints, summary markdown,
/// transcript self-introductions, and sequential anonymous fallbacks.
List<GiftCardSpeakerOption> extractGiftCardSpeakerOptions({
  required Iterable<({String text, int speakerId, String? personId, bool isUser})> segments,
  Iterable<String> summaryMarkdowns = const [],
  Map<String, String> peopleById = const {},
  String ownerName = '',
  required bool zh,
  int maxOptions = 8,
}) {
  final namedByKey = <String, _SpeakerCandidate>{};
  final anonBySpeakerId = <int, ({int count, int chars, String bestQuote})>{};
  _SpeakerCandidate? owner;

  void mergeNamed({
    required String baseName,
    required String displayName,
    String role = '',
    String sampleQuote = '',
    int count = 0,
    int chars = 0,
    int tier = 1,
  }) {
    final key = _normalizePersonKey(baseName);
    if (key.isEmpty) return;
    final existing = namedByKey[key];
    if (existing == null) {
      namedByKey[key] = _SpeakerCandidate(
        displayName: displayName,
        role: role,
        sampleQuote: sampleQuote,
        count: count,
        chars: chars,
        isNamed: true,
        tier: tier,
      );
      return;
    }
    if (tier < existing.tier) existing.tier = tier;
    final hasAliasNew = displayName.contains('（') || displayName.contains('(');
    final hasAliasOld = existing.displayName.contains('（') || existing.displayName.contains('(');
    if (hasAliasNew && !hasAliasOld) {
      existing.displayName = displayName;
    } else if (hasAliasNew == hasAliasOld && displayName.length > existing.displayName.length) {
      existing.displayName = displayName;
    }
    if (role.isNotEmpty && (existing.role.isEmpty || role.length > existing.role.length)) {
      existing.role = role;
    }
    if (sampleQuote.isNotEmpty && existing.sampleQuote.isEmpty) {
      existing.sampleQuote = sampleQuote;
    }
    existing.count += count;
    existing.chars += chars;
  }

  // Tier A: voiceprint-identified speakers and owner.
  final voiceprintByPersonId = <String, ({String name, int count, int chars, String bestQuote})>{};
  final anonTextsBySpeakerId = <int, List<String>>{};

  for (final seg in segments) {
    final text = seg.text.trim();
    if (text.isEmpty) continue;
    final cleanQuote = text.replaceAll(RegExp(r'\s+'), ' ');
    final snippet = cleanQuote.length > 28 ? '${cleanQuote.substring(0, 26)}…' : cleanQuote;

    if (seg.isUser) {
      final prev = owner;
      final isBetter = prev == null || (prev.sampleQuote.length < 12 && cleanQuote.length >= 12);
      owner = _SpeakerCandidate(
        displayName: ownerName.isNotEmpty ? ownerName : (zh ? '我' : 'You'),
        sampleQuote: isBetter ? snippet : prev.sampleQuote,
        count: (prev?.count ?? 0) + 1,
        chars: (prev?.chars ?? 0) + text.length,
        isUser: true,
        isNamed: true,
        tier: 0,
      );
      continue;
    }

    final pid = seg.personId;
    final mappedName = (pid != null && pid.isNotEmpty) ? (peopleById[pid] ?? '').trim() : '';
    if (mappedName.isNotEmpty) {
      final prev = voiceprintByPersonId[pid!];
      final isBetter = prev == null || (prev.bestQuote.length < 12 && cleanQuote.length >= 12);
      voiceprintByPersonId[pid] = (
        name: mappedName,
        count: (prev?.count ?? 0) + 1,
        chars: (prev?.chars ?? 0) + text.length,
        bestQuote: isBetter ? snippet : prev.bestQuote,
      );
    } else {
      final prev = anonBySpeakerId[seg.speakerId];
      final isBetter = prev == null || (prev.bestQuote.length < 12 && cleanQuote.length >= 12);
      anonBySpeakerId[seg.speakerId] = (
        count: (prev?.count ?? 0) + 1,
        chars: (prev?.chars ?? 0) + text.length,
        bestQuote: isBetter ? snippet : prev.bestQuote,
      );
      anonTextsBySpeakerId.putIfAbsent(seg.speakerId, () => []).add(text);
    }
  }

  for (final vp in voiceprintByPersonId.values) {
    mergeNamed(
      baseName: vp.name,
      displayName: vp.name,
      sampleQuote: vp.bestQuote,
      count: vp.count,
      chars: vp.chars,
      tier: 0,
    );
  }

  // Tier B: named participants extracted from summary markdowns.
  for (final rawMd in summaryMarkdowns) {
    if (rawMd.trim().isEmpty) continue;
    final lines = rawMd.replaceAll('\r\n', '\n').split('\n');
    var inSpeakerSection = false;
    for (var i = 0; i < lines.length; i++) {
      final line = _stripSimpleMarkdown(lines[i]);
      if (line.isEmpty) continue;

      if (RegExp(r'^#{1,2}\s+').hasMatch(line)) {
        final headingText = line.replaceFirst(RegExp(r'^#{1,2}\s+'), '').trim();
        inSpeakerSection = headingText.contains('嘉宾') ||
            headingText.contains('发言人') ||
            headingText.contains('主讲') ||
            headingText.contains('圆桌');
        continue;
      }

      final metaMatch = _metaParticipantRe.firstMatch(line);
      if (metaMatch != null) {
        final value = metaMatch.group(2)!.trim();
        final tokens = _splitParticipants(value);
        String nextLineRole = '';
        if (tokens.length == 1 && i + 1 < lines.length) {
          final nextLine = _stripSimpleMarkdown(lines[i + 1]);
          final roleMatch = _metaRoleRe.firstMatch(nextLine);
          if (roleMatch != null) {
            nextLineRole = roleMatch.group(2)!.trim();
          }
        }
        for (final token in tokens) {
          final parsed = _parseParticipantToken(token);
          if (parsed == null) continue;
          mergeNamed(
            baseName: parsed.baseName,
            displayName: parsed.displayName,
            role: parsed.role.isNotEmpty ? parsed.role : nextLineRole,
            tier: 1,
          );
        }
        continue;
      }

      if (line.startsWith('### ')) {
        final h3 = line.substring(4).trim();
        final sepMatch = RegExp(r'\s*(?:·|—| - )\s*').firstMatch(h3);
        if (sepMatch != null) {
          final left = h3.substring(0, sepMatch.start).trim();
          final right = h3.substring(sepMatch.end).trim();
          if (left.length <= 16) {
            final parsed = _parseParticipantToken(left);
            if (parsed != null) {
              mergeNamed(
                baseName: parsed.baseName,
                displayName: parsed.displayName,
                role: right.isNotEmpty ? right : parsed.role,
                tier: 1,
              );
            }
          }
        } else if (inSpeakerSection && h3.length <= 16) {
          final parsed = _parseParticipantToken(h3);
          if (parsed != null) {
            mergeNamed(
              baseName: parsed.baseName,
              displayName: parsed.displayName,
              role: parsed.role,
              tier: 1,
            );
          }
        }
      }
    }
  }

  // Tier C: self-introduction extraction from anonymous transcript segments.
  final claimedSpeakerIds = <int>{};
  for (final entry in anonTextsBySpeakerId.entries) {
    final sid = entry.key;
    String? detectedName;
    for (final text in entry.value) {
      final m = _selfIntroCallRe.firstMatch(text) ??
          _selfIntroGreetingRe.firstMatch(text) ??
          _selfIntroRoleRe.firstMatch(text);
      if (m == null) continue;
      final candidate = m.group(1)!.trim();
      if (_kSelfIntroStoplist.contains(candidate) || _isInvalidPersonName(candidate)) continue;
      detectedName = candidate;
      break;
    }
    if (detectedName != null) {
      claimedSpeakerIds.add(sid);
      final stats = anonBySpeakerId[sid]!;
      mergeNamed(
        baseName: detectedName,
        displayName: detectedName,
        sampleQuote: stats.bestQuote,
        count: stats.count,
        chars: stats.chars,
        tier: 2,
      );
    }
  }

  // Order named non-user guests: voiceprint (0) -> summary (1) -> self-intro (2), preserving insertion order within tier.
  final namedGuests = namedByKey.values.toList()..sort((a, b) => a.tier.compareTo(b.tier));

  final results = <GiftCardSpeakerOption>[
    for (final g in namedGuests)
      GiftCardSpeakerOption(
        displayName: g.displayName,
        queryValue: g.role.isNotEmpty ? '${g.displayName}（${g.role}）' : g.displayName,
        role: g.role,
        sampleQuote: g.sampleQuote,
        segmentCount: g.count,
        isUser: false,
        isNamed: true,
      ),
  ];

  // Tier D: sequential anonymous fallback (sorted strictly by count desc, then chars desc).
  final unclaimed = anonBySpeakerId.entries
      .where((e) => !claimedSpeakerIds.contains(e.key))
      .toList()
    ..sort((a, b) {
      final byCount = b.value.count.compareTo(a.value.count);
      if (byCount != 0) return byCount;
      return b.value.chars.compareTo(a.value.chars);
    });

  final namedCount = namedGuests.length;
  final fallbackLimit = namedCount >= 2 ? 0 : (namedCount == 1 ? 2 : 5);
  for (var i = 0; i < unclaimed.length && i < fallbackLimit; i++) {
    final stats = unclaimed[i].value;
    final label = namedCount == 1
        ? (zh ? '其他嘉宾 ${i + 1}' : 'Other guest ${i + 1}')
        : (zh ? '嘉宾 ${i + 1}' : 'Guest ${i + 1}');
    final queryValue = stats.bestQuote.isEmpty
        ? label
        : (zh ? '$label（代表原话：${stats.bestQuote}）' : '$label (quote: ${stats.bestQuote})');
    results.add(GiftCardSpeakerOption(
      displayName: label,
      queryValue: queryValue,
      sampleQuote: stats.bestQuote,
      segmentCount: stats.count,
      isUser: false,
      isNamed: false,
    ));
  }

  if (owner != null) {
    results.add(GiftCardSpeakerOption(
      displayName: owner.displayName,
      queryValue: owner.displayName,
      sampleQuote: owner.sampleQuote,
      segmentCount: owner.count,
      isUser: true,
      isNamed: true,
    ));
  }

  return results.take(maxOptions).toList();
}

/// User-selected options returned from [showGiftCardOptionsSheet].
class GiftCardGenerationConfig {
  const GiftCardGenerationConfig({
    this.targetSpeaker,
    this.depth = 'card',
    this.openExisting = false,
  });

  final String? targetSpeaker;
  final String depth;
  final bool openExisting;
}

/// Presents member/guest focus and richness picker before generating a gift quote card.
Future<GiftCardGenerationConfig?> showGiftCardOptionsSheet(
  BuildContext context, {
  required List<GiftCardSpeakerOption> speakers,
  required bool hasExistingCard,
}) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return showOmiSheet<GiftCardGenerationConfig>(
    context: context,
    title: zh ? '生成伴手礼金句卡' : 'Gift quote card',
    padding: EdgeInsets.zero,
    builder: (sheetCtx) => _GiftCardOptionsSheetBody(
      speakers: speakers,
      hasExistingCard: hasExistingCard,
      zh: zh,
      onDone: (cfg) => Navigator.pop(sheetCtx, cfg),
    ),
  );
}

class _GiftCardOptionsSheetBody extends StatefulWidget {
  const _GiftCardOptionsSheetBody({
    required this.speakers,
    required this.hasExistingCard,
    required this.zh,
    required this.onDone,
  });

  final List<GiftCardSpeakerOption> speakers;
  final bool hasExistingCard;
  final bool zh;
  final ValueChanged<GiftCardGenerationConfig> onDone;

  @override
  State<_GiftCardOptionsSheetBody> createState() => _GiftCardOptionsSheetBodyState();
}

class _GiftCardOptionsSheetBodyState extends State<_GiftCardOptionsSheetBody> {
  String _selectedTarget = ''; // '' = auto, '__all__' = whole event, else speaker queryValue
  String _depth = 'card';
  final _customNameCtrl = TextEditingController();

  @override
  void dispose() {
    _customNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.hasExistingCard) ...[
              Material(
                color: HmColors.primary.withValues(alpha: HmColors.isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => widget.onDone(const GiftCardGenerationConfig(openExisting: true)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Icon(Icons.auto_awesome_mosaic_outlined, size: 18, color: HmColors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            zh ? '直接查看已生成的金句卡' : 'Open existing quote card',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HmColors.primary),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, size: 18, color: HmColors.primary),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              zh ? '提炼范围' : 'Scope',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _choiceCard(
                    selected: _selectedTarget.isEmpty && _customNameCtrl.text.trim().isEmpty,
                    title: zh ? '自动识别主嘉宾' : 'Auto main guest',
                    subtitle: zh ? '智能选主讲人' : 'Primary speaker',
                    onTap: () => setState(() {
                      _selectedTarget = '';
                      _customNameCtrl.clear();
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _choiceCard(
                    selected: _selectedTarget == '__all__' && _customNameCtrl.text.trim().isEmpty,
                    title: zh ? '全场综合' : 'Whole event',
                    subtitle: zh ? '覆盖全部嘉宾' : 'All speakers',
                    onTap: () => setState(() {
                      _selectedTarget = '__all__';
                      _customNameCtrl.clear();
                    }),
                  ),
                ),
              ],
            ),
            if (widget.speakers.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                zh ? '或指定某位成员' : 'Or focus a member',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
              ),
              const SizedBox(height: 8),
              if (widget.speakers.length > 4)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 224),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: widget.speakers.length,
                    itemBuilder: (_, index) => _buildSpeakerTile(widget.speakers[index], zh),
                  ),
                )
              else
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [for (final spk in widget.speakers) _buildSpeakerTile(spk, zh)],
                ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _customNameCtrl,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 14, color: HmColors.text),
              decoration: InputDecoration(
                hintText: zh ? '或手动输入嘉宾姓名（如：凯特琳）' : 'Or type guest name (e.g. Caitlin)',
                hintStyle: const TextStyle(fontSize: 13, color: HmColors.textTertiary),
                prefixIcon: const Icon(Icons.person_search_outlined, size: 18),
                filled: true,
                fillColor: HmColors.chipBg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              zh ? '卡片丰富度' : 'Card depth',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _choiceCard(
                    selected: _depth == 'card',
                    title: zh ? '精简伴手礼' : 'Single card',
                    subtitle: zh ? '3–4 条观点 · 单图' : '3–4 insights · 1 image',
                    onTap: () => setState(() => _depth = 'card'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _choiceCard(
                    selected: _depth == 'detailed',
                    title: zh ? '深度观点集' : 'Deep carousel',
                    subtitle: zh ? '5–6 条论据 · 多图' : '5–6 insights · slides',
                    onTap: () => setState(() => _depth = 'detailed'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: HmColors.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: () {
                final custom = _customNameCtrl.text.trim();
                final target = custom.isNotEmpty
                    ? custom
                    : (_selectedTarget.isEmpty ? null : _selectedTarget);
                widget.onDone(GiftCardGenerationConfig(targetSpeaker: target, depth: _depth));
              },
              child: Text(zh ? '生成金句卡' : 'Generate quote card'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeakerTile(GiftCardSpeakerOption spk, bool zh) {
    final title = spk.isUser
        ? (zh ? '${spk.displayName}（我）' : '${spk.displayName} (You)')
        : (!spk.isNamed && spk.segmentCount > 0
            ? '${spk.displayName} · ${spk.segmentCount}${zh ? '句' : ' turns'}'
            : spk.displayName);
    final subtitle = spk.role.isNotEmpty ? spk.role : spk.sampleQuote;
    return _speakerTile(
      selected: _selectedTarget == spk.queryValue && _customNameCtrl.text.trim().isEmpty,
      title: title,
      subtitle: subtitle,
      onTap: () => setState(() {
        _selectedTarget = spk.queryValue;
        _customNameCtrl.clear();
      }),
    );
  }

  Widget _speakerTile({
    required bool selected,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: selected ? HmColors.primary.withValues(alpha: HmColors.isDark ? 0.16 : 0.08) : HmColors.chipBg,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected ? HmColors.primary : HmColors.textTertiary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HmColors.text),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: HmColors.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _choiceCard({
    required bool selected,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? HmColors.primary.withValues(alpha: HmColors.isDark ? 0.18 : 0.10) : HmColors.chipBg,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? HmColors.primary.withValues(alpha: 0.5) : Colors.transparent,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? HmColors.primary : HmColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: HmColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive preview & export studio for social gift cards and polished summary cards.
class ShareCardStudioPage extends StatefulWidget {
  const ShareCardStudioPage({
    super.key,
    required this.content,
    this.initialLayout,
    this.initialTheme = ShareCardThemeStyle.paper,
    this.onRegenerateWithMember,
  });

  final ShareCardContent content;
  final ShareCardLayout? initialLayout;
  final ShareCardThemeStyle initialTheme;
  final VoidCallback? onRegenerateWithMember;

  @override
  State<ShareCardStudioPage> createState() => _ShareCardStudioPageState();
}

class _ShareCardStudioPageState extends State<ShareCardStudioPage> {
  late final ShareCardContent _content = widget.content;
  late ShareCardLayout _layout = widget.initialLayout ?? defaultShareCardLayoutForTemplate(widget.content.templateId);
  late ShareCardThemeStyle _theme = widget.initialTheme;
  bool _showDateAndLocation = true;
  bool _showGiver = true;
  bool _showWatermark = true;
  bool _exporting = false;
  int _carouselPage = 0;

  final _pageController = PageController(viewportFraction: 0.90);
  final _shareButtonKey = GlobalKey();
  final _singleCardKey = GlobalKey();
  final List<GlobalKey> _carouselExportKeys = [];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  int get _carouselCount {
    final slideItems = _content.visibleItems.where((i) => !i.isTask).length;
    return 1 + slideItems.clamp(0, 6);
  }

  void _ensureCarouselKeys(int count) {
    while (_carouselExportKeys.length < count) {
      _carouselExportKeys.add(GlobalKey());
    }
  }

  Future<XFile> _captureBoundary(GlobalKey key, String name) async {
    final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      throw StateError('Card boundary not ready for capture');
    }
    final image = await boundary.toImage(pixelRatio: 3.0);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw StateError('Unable to encode PNG');
      return XFile.fromData(
        byteData.buffer.asUint8List(),
        mimeType: 'image/png',
        name: name,
      );
    } finally {
      image.dispose();
    }
  }

  Future<void> _exportAndShare() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final files = <XFile>[];
      final names = <String>[];
      if (_layout == ShareCardLayout.carousel) {
        final count = _carouselCount;
        _ensureCarouselKeys(count);
        await WidgetsBinding.instance.endOfFrame;
        for (var i = 0; i < count; i++) {
          final fileName = 'hollamuse-card-${i + 1}.png';
          files.add(await _captureBoundary(_carouselExportKeys[i], fileName));
          names.add(fileName);
        }
      } else {
        final fileName = 'hollamuse-${_layout.name}.png';
        files.add(await _captureBoundary(_singleCardKey, fileName));
        names.add(fileName);
      }
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(
        files: files,
        fileNameOverrides: names,
        sharePositionOrigin: shareSheetOrigin(_shareButtonKey),
      ));
    } catch (_) {
      if (mounted) OmiFeedback.error(context, context.l10n.somethingWentWrongTryAgain);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _openEditSheet() async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final guestCtrl = TextEditingController(text: _content.guestName);
    final roleCtrl = TextEditingController(text: _content.guestRole);
    final titleCtrl = TextEditingController(text: _content.title);
    final quoteCtrl = TextEditingController(text: _content.heroQuote);
    final giverCtrl = TextEditingController(text: _content.giverName);

    final updated = await showOmiSheet<bool>(
      context: context,
      title: zh ? '微调卡片内容' : 'Edit card',
      padding: EdgeInsets.zero,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _editField(zh ? '嘉宾 / 合作方称呼' : 'Guest name', guestCtrl),
                const SizedBox(height: 10),
                _editField(zh ? '一句话头衔（可选）' : 'Role (optional)', roleCtrl),
                const SizedBox(height: 10),
                _editField(zh ? '卡片主标题' : 'Card title', titleCtrl),
                const SizedBox(height: 10),
                _editField(zh ? '主金句' : 'Hero quote', quoteCtrl, maxLines: 3),
                const SizedBox(height: 10),
                _editField(zh ? '整理人署名' : 'Curated by', giverCtrl),
                if (_content.items.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    zh ? '选择要展示的要点' : 'Visible points',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  for (final item in _content.items)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: item.visible,
                      title: Text(
                        item.title.isNotEmpty ? item.title : item.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, color: HmColors.text),
                      ),
                      onChanged: (v) => setSheetState(() => item.visible = v ?? true),
                    ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: HmColors.primary,
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pop(sheetCtx, true),
                  child: Text(zh ? '应用修改' : 'Apply'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (updated == true && mounted) {
      setState(() {
        _content.guestName = guestCtrl.text.trim();
        _content.guestRole = roleCtrl.text.trim();
        _content.title = titleCtrl.text.trim();
        _content.heroQuote = quoteCtrl.text.trim();
        _content.giverName = giverCtrl.text.trim();
        _carouselPage = _carouselPage.clamp(0, _carouselCount - 1);
      });
    }
    guestCtrl.dispose();
    roleCtrl.dispose();
    titleCtrl.dispose();
    quoteCtrl.dispose();
    giverCtrl.dispose();
  }

  Widget _editField(String label, TextEditingController controller, {int maxLines = 1}) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      style: TextStyle(fontSize: 14, color: HmColors.text),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: HmColors.card,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: HmColors.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: HmColors.divider),
        ),
        isDense: true,
      ),
    );
  }

  Future<void> _openWatermarkSheet() async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    await showOmiSheet<void>(
      context: context,
      title: zh ? '卡片印记' : 'Card stamp',
      padding: EdgeInsets.zero,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(zh ? '显示日期与地点' : 'Show date & location'),
                  value: _showDateAndLocation,
                  onChanged: (v) {
                    setSheetState(() => _showDateAndLocation = v);
                    setState(() => _showDateAndLocation = v);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(zh ? '显示“由我整理赠予”署名' : 'Show curator signature'),
                  value: _showGiver,
                  onChanged: (v) {
                    setSheetState(() => _showGiver = v);
                    setState(() => _showGiver = v);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(zh ? '显示 Hollamuse 极简水印' : 'Show Hollamuse watermark'),
                  value: _showWatermark,
                  onChanged: (v) {
                    setSheetState(() => _showWatermark = v);
                    setState(() => _showWatermark = v);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final carouselCount = _carouselCount;
    _ensureCarouselKeys(carouselCount);

    return Scaffold(
      backgroundColor: HmColors.page,
      appBar: AppBar(
        backgroundColor: HmColors.page,
        elevation: 0,
        title: Text(
          zh ? '分享卡片' : 'Share Card',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: HmColors.text),
        ),
        iconTheme: IconThemeData(color: HmColors.text),
        actions: [
          if (widget.onRegenerateWithMember != null)
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                widget.onRegenerateWithMember!();
              },
              icon: const Icon(Icons.switch_account_outlined, size: 17),
              label: Text(zh ? '换成员' : 'Switch'),
              style: TextButton.styleFrom(foregroundColor: HmColors.primary),
            ),
        ],
      ),
      body: Stack(
        children: [
          // Offscreen capture tree for multi-slide carousel export at exact 375pt width.
          if (_layout == ShareCardLayout.carousel)
            Positioned(
              left: -2000,
              top: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < carouselCount; i++)
                    RepaintBoundary(
                      key: _carouselExportKeys[i],
                      child: ShareCardCanvas(
                        content: _content,
                        layout: ShareCardLayout.carousel,
                        themeStyle: _theme,
                        slideIndex: i,
                        totalSlides: carouselCount,
                        showDateAndLocation: _showDateAndLocation,
                        showGiver: _showGiver,
                        showWatermark: _showWatermark,
                        zh: zh,
                      ),
                    ),
                ],
              ),
            ),
          Column(
            children: [
              Expanded(
                child: _layout == ShareCardLayout.carousel
                    ? Column(
                        children: [
                          Expanded(
                            child: PageView.builder(
                              controller: _pageController,
                              itemCount: carouselCount,
                              onPageChanged: (idx) => setState(() => _carouselPage = idx),
                              itemBuilder: (ctx, i) => Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: ShareCardCanvas(
                                      content: _content,
                                      layout: ShareCardLayout.carousel,
                                      themeStyle: _theme,
                                      slideIndex: i,
                                      totalSlides: carouselCount,
                                      showDateAndLocation: _showDateAndLocation,
                                      showGiver: _showGiver,
                                      showWatermark: _showWatermark,
                                      zh: zh,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (carouselCount > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (var i = 0; i < carouselCount; i++)
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 180),
                                      margin: const EdgeInsets.symmetric(horizontal: 3),
                                      width: i == _carouselPage ? 16 : 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: i == _carouselPage ? HmColors.primary : HmColors.divider,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      )
                    : Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: RepaintBoundary(
                              key: _singleCardKey,
                              child: ShareCardCanvas(
                                content: _content,
                                layout: _layout,
                                themeStyle: _theme,
                                showDateAndLocation: _showDateAndLocation,
                                showGiver: _showGiver,
                                showWatermark: _showWatermark,
                                zh: zh,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
              _buildBottomDock(zh, carouselCount),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomDock(bool zh, int carouselCount) {
    return Container(
      decoration: BoxDecoration(
        color: HmColors.card,
        border: Border(top: BorderSide(color: HmColors.divider, width: 0.6)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final style in ShareCardLayout.values) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(style.label(zh: zh)),
                          selected: _layout == style,
                          onSelected: (_) => setState(() {
                            _layout = style;
                            _carouselPage = 0;
                          }),
                          selectedColor: HmColors.primary.withValues(alpha: 0.14),
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: _layout == style ? FontWeight.w600 : FontWeight.w500,
                            color: _layout == style ? HmColors.primary : HmColors.textSecondary,
                          ),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                          side: BorderSide(
                            color: _layout == style ? HmColors.primary.withValues(alpha: 0.45) : HmColors.divider,
                          ),
                          showCheckmark: false,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final t in ShareCardThemeStyle.values)
                            GestureDetector(
                              onTap: () => setState(() => _theme = t),
                              child: Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        color: t.palette.swatch,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: _theme == t ? HmColors.primary : HmColors.divider,
                                          width: _theme == t ? 2.2 : 1,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      t.label(zh: zh),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: _theme == t ? FontWeight.w600 : FontWeight.w400,
                                        color: _theme == t ? HmColors.text : HmColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  _dockToolButton(
                    icon: Icons.edit_outlined,
                    label: zh ? '编辑' : 'Edit',
                    onTap: _openEditSheet,
                  ),
                  const SizedBox(width: 4),
                  _dockToolButton(
                    icon: Icons.tune_rounded,
                    label: zh ? '印记' : 'Stamp',
                    onTap: _openWatermarkSheet,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: _shareButtonKey,
                onPressed: _exporting ? null : _exportAndShare,
                icon: _exporting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(
                  _layout == ShareCardLayout.carousel && carouselCount > 1
                      ? (zh ? '分享全部 $carouselCount 张图片' : 'Share $carouselCount slides')
                      : (zh ? '分享高清图片' : 'Share HD image'),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: HmColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dockToolButton({required IconData icon, required String label, required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: HmColors.textSecondary),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 10.5, color: HmColors.textSecondary, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

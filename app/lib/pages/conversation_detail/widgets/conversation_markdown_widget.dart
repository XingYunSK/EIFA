import 'package:flutter/material.dart';

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

final RegExp _emptySpeakerMetadataLinePattern = RegExp(
  r'^\s*>?\s*(?:[-*]\s*)?\*{0,2}(?:参与人|参会人|Participants?)\*{0,2}\s*[：:]\s*(?:(?:spk|speaker)[ _]?[a-z0-9_]+|[、,，;；/·\s])*$',
  caseSensitive: false,
);
final RegExp _unorderedListItemPattern = RegExp(r'^([ \t]*)([-*+]\s+.*)$');
final RegExp _indentedUnorderedListItemPattern = RegExp(r'^[ \t]{2,}[-*+]\s+');
final RegExp _allBoldBulletHeaderPattern = RegExp(r'^[-*+]\s+\*\*[^*\n]+\*\*\s*$');

/// Restores 2-space nested indentation for unordered list blocks that were
/// previously flattened by stripping leading spaces (e.g. old summaries where
/// sub-bullets under `- **小标题**` or enumeration items after `包括：` lost
/// their indentation). Blocks that already contain indented items and fenced
/// code blocks are left untouched.
List<String> _restoreFlattenedBulletNesting(List<String> lines) {
  final result = List<String>.from(lines);
  var i = 0;
  var inFence = false;

  while (i < result.length) {
    final trimmed = result[i].trimLeft();
    if (trimmed.startsWith('```')) {
      inFence = !inFence;
      i++;
      continue;
    }
    if (inFence) {
      i++;
      continue;
    }

    if (!_unorderedListItemPattern.hasMatch(result[i])) {
      i++;
      continue;
    }

    final blockStart = i;
    while (i < result.length) {
      final lineTrimmed = result[i].trimLeft();
      if (lineTrimmed.startsWith('```') || !_unorderedListItemPattern.hasMatch(result[i])) {
        break;
      }
      i++;
    }
    final blockEnd = i;

    var hasIndented = false;
    for (var j = blockStart; j < blockEnd; j++) {
      if (_indentedUnorderedListItemPattern.hasMatch(result[j])) {
        hasIndented = true;
        break;
      }
    }
    if (hasIndented) continue;

    var inBoldHeaderGroup = false;
    var enumIndent = 0;
    var inSemicolonRun = false;

    for (var j = blockStart; j < blockEnd; j++) {
      final raw = result[j];
      final match = _unorderedListItemPattern.firstMatch(raw);
      if (match == null) continue;
      final body = match.group(2)!;
      final trimmedBody = body.trimRight();

      if (_allBoldBulletHeaderPattern.hasMatch(trimmedBody)) {
        inBoldHeaderGroup = true;
        enumIndent = 0;
        inSemicolonRun = false;
        result[j] = trimmedBody;
        continue;
      }

      if (enumIndent > 0) {
        if (trimmedBody.endsWith('；') || trimmedBody.endsWith(';')) {
          inSemicolonRun = true;
          result[j] = '${' ' * enumIndent}$trimmedBody';
          continue;
        }
        if (inSemicolonRun && trimmedBody.endsWith('。')) {
          inSemicolonRun = false;
          enumIndent = 0;
          // Final item closing a semicolon-separated enumeration stays at the enum level.
          final targetIndent = inBoldHeaderGroup ? 4 : 2;
          result[j] = '${' ' * targetIndent}$trimmedBody';
          continue;
        }
        inSemicolonRun = false;
        enumIndent = 0;
      }

      final baseIndent = inBoldHeaderGroup ? 2 : 0;
      result[j] = '${' ' * baseIndent}$trimmedBody';

      if ((trimmedBody.endsWith('：') || trimmedBody.endsWith(':')) && j + 1 < blockEnd) {
        final nextMatch = _unorderedListItemPattern.firstMatch(result[j + 1]);
        final nextBody = nextMatch?.group(2)?.trimRight() ?? '';
        if (!_allBoldBulletHeaderPattern.hasMatch(nextBody) &&
            (nextBody.endsWith('；') || nextBody.endsWith(';'))) {
          enumIndent = baseIndent + 2;
          inSemicolonRun = false;
        }
      }
    }
  }
  return result;
}

/// Normalizes Markdown bold delimiters around CJK text and punctuation, drops
/// empty/placeholder speaker metadata lines, keeps consecutive blockquote
/// metadata lines on separate rows, and restores flattened nested bullets.
String normalizeMarkdownForCjk(String content) {
  if (content.isEmpty) return content;

  // 1. Line-level hygiene: drop anonymous/empty speaker metadata rows, keep
  //    consecutive blockquote fields separated by Markdown hard line breaks,
  //    and restore indentation for flattened bold-title bullet groups.
  final rawLines = content.split('\n');
  final filteredLines = <String>[];
  for (final line in rawLines) {
    if (_emptySpeakerMetadataLinePattern.hasMatch(line)) {
      continue;
    }
    filteredLines.add(line);
  }
  for (var i = 0; i < filteredLines.length - 1; i++) {
    final current = filteredLines[i];
    final next = filteredLines[i + 1];
    final currentIsQuote = current.trimLeft().startsWith('>');
    final nextIsQuote = next.trimLeft().startsWith('>');
    if (currentIsQuote && nextIsQuote) {
      final afterMarker = current.trimLeft().substring(1).trim();
      if (afterMarker.isNotEmpty && !current.endsWith('  ')) {
        filteredLines[i] = '$current  ';
      }
    }
  }
  final restoredLines = _restoreFlattenedBulletNesting(filteredLines);
  final normalizedLines = restoredLines.join('\n');

  if (!normalizedLines.contains('**')) return normalizedLines;
  final codePattern = RegExp(r'(```[\s\S]*?```|`[^`\n]+`)');
  final buffer = StringBuffer();
  var cursor = 0;
  for (final match in codePattern.allMatches(normalizedLines)) {
    if (match.start > cursor) {
      buffer.write(_normalizeCjkBoldSegment(normalizedLines.substring(cursor, match.start)));
    }
    buffer.write(match.group(0));
    cursor = match.end;
  }
  if (cursor < normalizedLines.length) {
    buffer.write(_normalizeCjkBoldSegment(normalizedLines.substring(cursor)));
  }
  return buffer.toString();
}

String _normalizeCjkBoldSegment(String segment) {
  var text = segment;
  // 1. Move trailing punctuation (e.g. `：` / `:` / `，`) outside closing `**`,
  //    and strip stray horizontal spaces right before closing `**`.
  text = text.replaceAllMapped(
    RegExp(r'\*\*([^\*\n]+?)[ \t]*([：:；;，,。！？!?])[ \t]*\*\*'),
    (m) => '**${m[1]!.trim()}**${m[2]}',
  );
  // 2. Trim accidental horizontal whitespace directly inside `** ... **`.
  //    Never use `\s` here: it would match newlines between consecutive bold lines!
  text = text.replaceAllMapped(
    RegExp(r'\*\*[ \t]+([^\*\n]*?\S)[ \t]*\*\*'),
    (m) => '**${m[1]!.trim()}**',
  );
  text = text.replaceAllMapped(
    RegExp(r'\*\*(\S[^\*\n]*?)[ \t]+\*\*'),
    (m) => '**${m[1]!.trim()}**',
  );
  // 3. Ensure closing `**` preceded by closing/CJK punctuation and immediately
  //    followed by a non-space, non-punctuation character gets a separating space
  //    so CommonMark recognizes it as right-flanking.
  text = text.replaceAllMapped(
    RegExp(r'(\*\*[^\*\n]+?[”’》」】）)\]])\*\*([^\s\p{P}])', unicode: true),
    (m) => '${m[1]}** ${m[2]}',
  );
  return text;
}

/// Vertical space around conversation-summary headers (#5622; Omi v8 `.sum h4`: 26 above, 6 below).
///
/// `flutter_markdown` defaults every `h*Padding` to zero, so #–######
/// sections sat flush against the previous block. Keep list / paragraph
/// spacing unchanged — only headers get this breathing room.
const EdgeInsets conversationMarkdownHeaderPadding = EdgeInsets.only(top: 26, bottom: 6);

/// Distinct heading hierarchy, comfortable CJK body rhythm, clean tinted
/// metadata blockquote, and nested bullet spacing.
MarkdownStyleSheet _conversationMarkdownStyle(BuildContext context) {
  final style = OmiType.body.copyWith(
    fontSize: 15,
    height: 1.62,
    color: OmiColors.textPrimary.withValues(alpha: 0.88),
  );
  final headingColor = OmiColors.textPrimary;
  final isDark = HmColors.isDark;

  return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
    a: style.copyWith(color: HmColors.accent),
    p: style,
    pPadding: const EdgeInsets.only(bottom: 10),
    h1: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.35, color: headingColor),
    h2: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.35, color: headingColor),
    h3: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.4, color: headingColor),
    h4: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.4, color: headingColor),
    h5: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.4, color: headingColor),
    h6: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.4, color: headingColor),
    h1Padding: const EdgeInsets.only(top: 22, bottom: 10),
    h2Padding: const EdgeInsets.only(top: 24, bottom: 8),
    h3Padding: const EdgeInsets.only(top: 18, bottom: 6),
    h4Padding: const EdgeInsets.only(top: 14, bottom: 4),
    h5Padding: const EdgeInsets.only(top: 14, bottom: 4),
    h6Padding: const EdgeInsets.only(top: 14, bottom: 4),
    listBullet: style,
    listIndent: 22,
    listBulletPadding: const EdgeInsets.only(right: 6),
    blockSpacing: 8,
    blockquote: style.copyWith(
      fontSize: 13.5,
      height: 1.55,
      color: OmiColors.textSecondary,
      backgroundColor: Colors.transparent,
    ),
    blockquotePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    blockquoteDecoration: BoxDecoration(
      color: isDark ? OmiColors.surface2 : const Color(0xFFF3F6FB),
      borderRadius: const BorderRadius.only(
        topRight: Radius.circular(10),
        bottomRight: Radius.circular(10),
        topLeft: Radius.circular(4),
        bottomLeft: Radius.circular(4),
      ),
      border: Border(
        left: BorderSide(color: HmColors.accent, width: 3),
      ),
    ),
    code: style.copyWith(
      fontSize: 13.5,
      backgroundColor: isDark ? OmiColors.surface2 : const Color(0xFFF1F3F8),
      decoration: TextDecoration.none,
      color: OmiColors.textPrimary,
      fontWeight: FontWeight.w500,
    ),
    strong: style.copyWith(fontWeight: FontWeight.w600, color: headingColor),
  );
}

Widget _buildMarkdownBullet(MarkdownBulletParameters parameters) {
  if (parameters.style == BulletStyle.orderedList) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        '${parameters.index + 1}.',
        textAlign: TextAlign.right,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.45,
          color: OmiColors.textSecondary,
        ),
      ),
    );
  }
  final level = parameters.nestLevel;
  if (level == 0) {
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Text(
        '•',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          height: 1.45,
          color: OmiColors.textPrimary.withValues(alpha: 0.72),
        ),
      ),
    );
  }
  if (level == 1) {
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Text(
        '◦',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          height: 1.45,
          color: OmiColors.textSecondary,
        ),
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text(
      '▪',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 11,
        height: 1.6,
        color: OmiColors.textTertiary,
      ),
    ),
  );
}

Widget _buildMarkdownCheckbox(bool checked) {
  return Padding(
    padding: const EdgeInsets.only(top: 3, right: 6),
    child: Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: checked ? HmColors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(4.5),
        border: Border.all(
          color: checked ? HmColors.accent : OmiColors.textTertiary.withValues(alpha: 0.6),
          width: 1.4,
        ),
      ),
      alignment: Alignment.center,
      child: checked ? const Icon(Icons.check_rounded, size: 11.5, color: Colors.white) : null,
    ),
  );
}

class ConversationMarkdownWidget extends StatefulWidget {
  final String content;
  final String searchQuery;
  final int currentResultIndex;
  final Function(ScrollController)? onScrollControllerReady;

  const ConversationMarkdownWidget({
    super.key,
    required this.content,
    this.searchQuery = '',
    this.currentResultIndex = -1,
    this.onScrollControllerReady,
  });

  @override
  State<ConversationMarkdownWidget> createState() => _ConversationMarkdownWidgetState();
}

class _ConversationMarkdownWidgetState extends State<ConversationMarkdownWidget> {
  final ScrollController _scrollController = ScrollController();
  final List<GlobalKey> _paragraphKeys = [];
  int _previousSearchResultIndex = -1;

  List<String> _paragraphs = [];

  @override
  void initState() {
    super.initState();
    _initializeParagraphs();
    widget.onScrollControllerReady?.call(_scrollController);
  }

  @override
  void didUpdateWidget(ConversationMarkdownWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.content != oldWidget.content) {
      _initializeParagraphs();
    }

    if (widget.currentResultIndex != _previousSearchResultIndex &&
        widget.currentResultIndex >= 0 &&
        widget.searchQuery.isNotEmpty) {
      _previousSearchResultIndex = widget.currentResultIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToSearchResult();
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _initializeParagraphs() {
    _paragraphs = widget.content.split('\n').where((p) => p.trim().isNotEmpty).toList();
    _paragraphKeys.clear();
    _paragraphKeys.addAll(List.generate(_paragraphs.length, (index) => GlobalKey()));
  }

  // Calculate which paragraph contains the current search result
  int _findParagraphForSearchResult() {
    if (widget.searchQuery.isEmpty || widget.currentResultIndex < 0) return -1;

    int currentMatchCount = 0;
    final searchQuery = widget.searchQuery.toLowerCase();

    for (int i = 0; i < _paragraphs.length; i++) {
      final paragraphText = _paragraphs[i].toLowerCase();

      // Count matches in this paragraph
      int paragraphMatches = 0;
      int startIndex = 0;
      while (true) {
        int index = paragraphText.indexOf(searchQuery, startIndex);
        if (index == -1) break;
        paragraphMatches++;
        startIndex = index + 1;
      }

      if (widget.currentResultIndex < currentMatchCount + paragraphMatches) {
        return i;
      }

      currentMatchCount += paragraphMatches;
    }

    return -1;
  }

  // Calculate the local search index within a specific paragraph
  int _getLocalSearchIndex(int paragraphIndex) {
    if (widget.searchQuery.isEmpty || widget.currentResultIndex < 0) return -1;

    int currentMatchCount = 0;
    final searchQuery = widget.searchQuery.toLowerCase();

    for (int i = 0; i < paragraphIndex; i++) {
      final paragraphText = _paragraphs[i].toLowerCase();
      int startIndex = 0;
      while (true) {
        int index = paragraphText.indexOf(searchQuery, startIndex);
        if (index == -1) break;
        currentMatchCount++;
        startIndex = index + 1;
      }
    }

    final currentParagraphText = _paragraphs[paragraphIndex].toLowerCase();
    int paragraphMatches = 0;
    int startIndex = 0;
    while (true) {
      int index = currentParagraphText.indexOf(searchQuery, startIndex);
      if (index == -1) break;
      paragraphMatches++;
      startIndex = index + 1;
    }

    if (widget.currentResultIndex >= currentMatchCount &&
        widget.currentResultIndex < currentMatchCount + paragraphMatches) {
      return widget.currentResultIndex - currentMatchCount;
    }

    return -1;
  }

  void _scrollToSearchResult() {
    if (!_scrollController.hasClients || widget.searchQuery.isEmpty) return;

    final targetParagraphIndex = _findParagraphForSearchResult();

    if (targetParagraphIndex >= 0 && targetParagraphIndex < _paragraphKeys.length) {
      final targetKey = _paragraphKeys[targetParagraphIndex];
      final context = targetKey.currentContext;

      if (context != null) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
          alignment: 0.40,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.content.isEmpty) {
      return const SizedBox.shrink();
    }

    return SelectionArea(
      child: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.searchQuery.isNotEmpty)
              ..._paragraphs.asMap().entries.map((entry) {
                final index = entry.key;
                final paragraph = entry.value;
                final localSearchIndex = _getLocalSearchIndex(index);

                // Reset global counter at the start of rendering
                if (index == 0) {
                  _resetGlobalCounter();
                }

                return Container(
                  key: index < _paragraphKeys.length ? _paragraphKeys[index] : null,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: _getMarkdownWidgetWithSearch(
                    context,
                    paragraph,
                    searchQuery: widget.searchQuery,
                    currentResultIndex: localSearchIndex,
                  ),
                );
              }).toList()
            else
              _getMarkdownWidgetWithSearch(context, widget.content),
          ],
        ),
      ),
    );
  }

  // Custom markdown widget with search functionality
  Widget _getMarkdownWidgetWithSearch(
    BuildContext context,
    String content, {
    String searchQuery = '',
    int currentResultIndex = -1,
  }) {
    String processedContent = normalizeMarkdownForCjk(content);

    // If there's a search query, inject highlight tags
    if (searchQuery.isNotEmpty) {
      processedContent = _highlightSearchInMarkdown(processedContent, searchQuery, currentResultIndex);
    }

    return MarkdownBody(
      selectable: false,
      shrinkWrap: true,
      builders: searchQuery.isNotEmpty ? {'highlight': _SearchHighlightBuilder()} : {},
      inlineSyntaxes: searchQuery.isNotEmpty ? [_SearchHighlightSyntax()] : [],
      bulletBuilder: _buildMarkdownBullet,
      checkboxBuilder: _buildMarkdownCheckbox,
      styleSheet: _conversationMarkdownStyle(context),
      data: processedContent,
    );
  }

  static void _resetGlobalCounter() {
    // Reset counter logic if needed
  }

  String _highlightSearchInMarkdown(String content, String searchQuery, int currentResultIndex) {
    if (searchQuery.isEmpty) return content;

    final pattern = RegExp.escape(searchQuery);
    final matches = RegExp(pattern, caseSensitive: false).allMatches(content);
    if (matches.isEmpty) return content;

    String result = content;
    int offset = 0;
    int matchIndex = 0;

    for (final match in matches) {
      final isCurrentMatch = matchIndex == currentResultIndex;

      final openTag = isCurrentMatch ? '{{H current}}' : '{{H}}';
      const closeTag = '{{/H}}';

      final start = match.start + offset;
      final end = match.end + offset;

      result = result.substring(0, start) + openTag + result.substring(start, end) + closeTag + result.substring(end);

      offset += openTag.length + closeTag.length;
      matchIndex++;
    }

    return result;
  }
}

/// A sliver-backed Markdown renderer for the conversation summary.
///
/// [MarkdownBody] eagerly lays out every parsed block when it is placed inside
/// the summary's shrink-wrapped scroll view. The normal path uses the
/// flutter_markdown AST widgets directly in a [SliverList], so only blocks in
/// or near the viewport participate in layout and paint. Search keeps the
/// paragraph-level structure used by the existing highlight/scroll behavior.
class ConversationMarkdownSliver extends StatefulWidget {
  final String content;
  final String searchQuery;
  final int currentResultIndex;
  final VoidCallback? onDoubleTap;

  const ConversationMarkdownSliver({
    super.key,
    required this.content,
    this.searchQuery = '',
    this.currentResultIndex = -1,
    this.onDoubleTap,
  });

  @override
  State<ConversationMarkdownSliver> createState() => _ConversationMarkdownSliverState();
}

class _ConversationMarkdownSliverState extends State<ConversationMarkdownSliver> {
  final List<GlobalKey> _paragraphKeys = [];
  List<String> _paragraphs = [];
  int _previousSearchResultIndex = -1;

  @override
  void initState() {
    super.initState();
    _initializeParagraphs();
  }

  @override
  void didUpdateWidget(ConversationMarkdownSliver oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.content != oldWidget.content) {
      _initializeParagraphs();
    }

    if (widget.currentResultIndex != _previousSearchResultIndex &&
        widget.currentResultIndex >= 0 &&
        widget.searchQuery.isNotEmpty) {
      _previousSearchResultIndex = widget.currentResultIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToSearchResult();
      });
    }
  }

  void _initializeParagraphs() {
    _paragraphs = normalizeMarkdownForCjk(widget.content).split('\n').where((p) => p.trim().isNotEmpty).toList();
    _paragraphKeys
      ..clear()
      ..addAll(List.generate(_paragraphs.length, (index) => GlobalKey()));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.content.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    if (widget.searchQuery.isNotEmpty) {
      return SliverList.builder(
        itemCount: _paragraphs.length,
        itemBuilder: (context, index) {
          final paragraph = _paragraphs[index];
          return Container(
            key: index < _paragraphKeys.length ? _paragraphKeys[index] : null,
            margin: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: widget.onDoubleTap,
              child: _buildMarkdownBody(
                context,
                _highlightSearchInMarkdown(paragraph, widget.searchQuery, _getLocalSearchIndex(index)),
                searchEnabled: true,
              ),
            ),
          );
        },
      );
    }

    return _LazyConversationMarkdown(
      data: normalizeMarkdownForCjk(widget.content),
      styleSheet: _conversationMarkdownStyle(context),
      bulletBuilder: _buildMarkdownBullet,
      checkboxBuilder: _buildMarkdownCheckbox,
      onDoubleTap: widget.onDoubleTap,
    );
  }

  Widget _buildMarkdownBody(BuildContext context, String content, {required bool searchEnabled}) {
    return MarkdownBody(
      selectable: false,
      shrinkWrap: true,
      builders: searchEnabled ? {'highlight': _SearchHighlightBuilder()} : {},
      inlineSyntaxes: searchEnabled ? [_SearchHighlightSyntax()] : [],
      bulletBuilder: _buildMarkdownBullet,
      checkboxBuilder: _buildMarkdownCheckbox,
      styleSheet: _conversationMarkdownStyle(context),
      data: content,
    );
  }

  int _getLocalSearchIndex(int paragraphIndex) {
    if (widget.searchQuery.isEmpty || widget.currentResultIndex < 0) return -1;

    int currentMatchCount = 0;
    final searchQuery = widget.searchQuery.toLowerCase();

    for (int i = 0; i < paragraphIndex; i++) {
      currentMatchCount += _countMatches(_paragraphs[i].toLowerCase(), searchQuery);
    }

    final paragraphMatches = _countMatches(_paragraphs[paragraphIndex].toLowerCase(), searchQuery);
    if (widget.currentResultIndex >= currentMatchCount &&
        widget.currentResultIndex < currentMatchCount + paragraphMatches) {
      return widget.currentResultIndex - currentMatchCount;
    }

    return -1;
  }

  int _countMatches(String text, String query) {
    if (query.isEmpty) return 0;
    var count = 0;
    var start = 0;
    while (true) {
      final index = text.indexOf(query, start);
      if (index == -1) return count;
      count++;
      start = index + query.length;
    }
  }

  void _scrollToSearchResult() {
    final targetParagraphIndex = _findParagraphForSearchResult();
    if (targetParagraphIndex >= 0 && targetParagraphIndex < _paragraphKeys.length) {
      final targetContext = _paragraphKeys[targetParagraphIndex].currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOut,
          alignment: 0.40,
        );
      }
    }
  }

  int _findParagraphForSearchResult() {
    if (widget.searchQuery.isEmpty || widget.currentResultIndex < 0) return -1;

    var currentMatchCount = 0;
    final searchQuery = widget.searchQuery.toLowerCase();
    for (int i = 0; i < _paragraphs.length; i++) {
      final paragraphMatches = _countMatches(_paragraphs[i].toLowerCase(), searchQuery);
      if (widget.currentResultIndex < currentMatchCount + paragraphMatches) return i;
      currentMatchCount += paragraphMatches;
    }
    return -1;
  }

  String _highlightSearchInMarkdown(String content, String searchQuery, int currentResultIndex) {
    if (searchQuery.isEmpty) return content;

    final matches = RegExp(RegExp.escape(searchQuery), caseSensitive: false).allMatches(content);
    if (matches.isEmpty) return content;

    var result = content;
    var offset = 0;
    var matchIndex = 0;
    for (final match in matches) {
      final isCurrentMatch = matchIndex == currentResultIndex;
      final openTag = isCurrentMatch ? '{{H current}}' : '{{H}}';
      const closeTag = '{{/H}}';
      final start = match.start + offset;
      final end = match.end + offset;
      result = result.substring(0, start) + openTag + result.substring(start, end) + closeTag + result.substring(end);
      offset += openTag.length + closeTag.length;
      matchIndex++;
    }
    return result;
  }
}

class _LazyConversationMarkdown extends Markdown {
  final VoidCallback? onDoubleTap;

  const _LazyConversationMarkdown({
    required super.data,
    required super.styleSheet,
    super.bulletBuilder,
    super.checkboxBuilder,
    this.onDoubleTap,
  });

  @override
  Widget build(BuildContext context, List<Widget>? children) {
    final markdownChildren = children ?? const <Widget>[];
    if (markdownChildren.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverList.builder(
      itemCount: markdownChildren.length,
      itemBuilder: (context, index) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: onDoubleTap,
        child: markdownChildren[index],
      ),
    );
  }
}

class _SearchHighlightSyntax extends md.InlineSyntax {
  _SearchHighlightSyntax() : super(r'(\{\{H(?: current)?\}\})(.*?)(\{\{/H\}\})');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final isCurrent = match.group(1)!.contains('current');
    final content = match.group(2) ?? '';

    final element = md.Element('highlight', [md.Text(content)]);
    if (isCurrent) {
      element.attributes['current'] = 'true';
    }
    parser.addNode(element);
    return true;
  }
}

// Custom builder for search highlighting
class _SearchHighlightBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    if (element.tag != 'highlight') return null;

    final isCurrent = element.attributes['current'] == 'true';

    return RichText(
      text: TextSpan(
        text: element.textContent,
        style: (preferredStyle ?? const TextStyle()).copyWith(
          backgroundColor: isCurrent ? OmiColors.warning : OmiColors.textTertiary,
          color: OmiColors.textPrimary,
        ),
      ),
    );
  }
}

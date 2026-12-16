import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'package:omi/backend/schema/structured.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/utils/note_citations.dart';
import 'conversation_section_sources.dart';
import 'conversation_markdown_widget.dart';
import 'recording_task.dart';

/// First-party notes retain section provenance; editing still addresses the complete summary.
///
/// Each heading is its own row so the section's sources control sits beside it instead of under
/// the prose. The row keeps the 44pt touch target with or without the control, so every heading
/// lines up the same whether or not its section has resolvable sources.
class NoteSectionsSliver extends StatefulWidget {
  final List<Section> sections;
  final List<Section> originalSections;
  final List<NoteClaim> claims;
  final List<TranscriptSegment> transcriptSegments;
  final String? conversationId;
  final ValueChanged<String>? onOpenSource;
  final VoidCallback? onDoubleTap;
  final DateTime? recordingStart;
  final bool hasAudio;

  const NoteSectionsSliver(
      {super.key,
      required this.sections,
      required this.originalSections,
      required this.transcriptSegments,
      this.conversationId,
      this.claims = const [],
      this.recordingStart,
      this.hasAudio = false,
      this.onOpenSource,
      this.onDoubleTap});

  @override
  State<NoteSectionsSliver> createState() => _NoteSectionsSliverState();
}

class _NoteSectionsSliverState extends State<NoteSectionsSliver> {
  final Set<String> _revealedKeys = {};

  void _toggleRevealed(String key) {
    setState(() {
      if (!_revealedKeys.remove(key)) {
        _revealedKeys.add(key);
      }
    });
  }

  Widget _minutesCard(BuildContext context, int index, int originalIndex) {
    final section = widget.sections[index];
    final open = widget.hasAudio ? widget.onOpenSource : null;
    final fromSection = widget.claims
        .where((claim) => claim.target == '/sections/$originalIndex/body_markdown' && claim.text.trim().isNotEmpty);
    List<String> sourceIds(Iterable<NoteClaim> matching) => [
          for (final claim in matching)
            for (final source in claim.evidenceSources ?? const [])
              if (source.sourceKind == 'speech' && source.sourceRef != null) source.sourceRef!,
        ];
    final bullet = RegExp(r'^ {0,3}[-*+] +');
    final lines = section.bodyMarkdown.trim().split('\n').where((line) => line.trim().isNotEmpty).toList();
    final hasPlainBulletList = lines.isNotEmpty && lines.every(bullet.hasMatch);
    final rows =
        hasPlainBulletList ? [for (final line in lines) line.replaceFirst(bullet, '')] : [section.bodyMarkdown];
    final knownIds = widget.transcriptSegments.map((segment) => segment.id).toSet();
    final original = widget.originalSections[originalIndex];
    final originalLines = original.bodyMarkdown.trim().split('\n').where((line) => line.trim().isNotEmpty).toList();
    final rawBullets = hasPlainBulletList && open != null
        ? originalLines
            .map((line) => repairNoteCitations(bullet.hasMatch(line) ? line.replaceFirst(bullet, '') : line, knownIds))
            .toList()
        : const <({String text, List<String> sourceIDs})>[];
    final matchingRawBullets = rawBullets.length == rows.length &&
        rows.indexed.every((entry) => rawBullets[entry.$1].text.trim() == entry.$2.trim());
    final originalSectionIds = [
      ...?original.sourceSegmentIds,
      for (final line in originalLines)
        ...repairNoteCitations(
          bullet.hasMatch(line) ? line.replaceFirst(bullet, '') : line,
          knownIds,
        ).sourceIDs,
    ].where(knownIds.contains).toSet().toList();
    final claimsByRow = <int, List<NoteClaim>>{};
    if (open != null && hasPlainBulletList) {
      for (final claim in fromSection) {
        final text = repairNoteCitations(claim.text, knownIds).text.trim();
        if (text.isEmpty) continue;
        final exact = rows.indexed.where((entry) => entry.$2.trim() == text).toList();
        final matches = exact.isNotEmpty ? exact : rows.indexed.where((entry) => entry.$2.contains(text)).toList();
        if (matches.length == 1) {
          (claimsByRow[matches.single.$1] ??= []).add(claim);
        }
      }
    }
    final sectionFallbackIds = originalSectionIds.isEmpty ? (section.sourceSegmentIds ?? const <String>[]) : originalSectionIds;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return HmCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (section.heading.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onDoubleTap: widget.onDoubleTap,
                child: Text(
                  section.heading,
                  style: HmType.cardTitle.copyWith(fontSize: 15.5, fontWeight: FontWeight.w600, color: HmColors.text),
                ),
              ),
            ),
          for (final (position, row) in rows.indexed) ...[
            if (position > 0) Divider(color: HmColors.divider, height: 14),
            Builder(builder: (context) {
              final rowKey = '$originalIndex:$position';
              final rowSpecificIds = [
                if (matchingRawBullets) ...rawBullets[position].sourceIDs,
                ...sourceIds(claimsByRow[position] ?? const []),
                if (!hasPlainBulletList) ...sourceIds(fromSection),
              ];
              final effectiveIds = rowSpecificIds.isNotEmpty ? rowSpecificIds : sectionFallbackIds;
              final sources = open == null
                  ? const <TranscriptSegment>[]
                  : ConversationSectionSourcesButton.resolve(effectiveIds, widget.transcriptSegments);
              final hasListen = open != null && sources.isNotEmpty;
              final convId = widget.conversationId;
              final canReveal = hasListen || convId != null;
              final revealed = canReveal && _revealedKeys.contains(rowKey);
              return GestureDetector(
                key: ValueKey('summary_row_$rowKey'),
                behavior: HitTestBehavior.opaque,
                onTap: canReveal ? () => _toggleRevealed(rowKey) : null,
                onDoubleTap: widget.onDoubleTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (hasPlainBulletList)
                            const Padding(
                              padding: EdgeInsetsDirectional.only(end: 8, top: 9),
                              child: Icon(Icons.circle, color: HmColors.steps, size: 5.5),
                            ),
                          Expanded(
                            child: MarkdownBody(
                              data: row,
                              styleSheet: MarkdownStyleSheet(
                                p: HmType.body.copyWith(
                                  fontSize: 14.5,
                                  height: 1.6,
                                  color: HmColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: revealed
                            ? Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (hasListen)
                                      ConversationSectionSourcesButton(
                                        heading: section.heading,
                                        sourceIDs: effectiveIds,
                                        transcriptSegments: widget.transcriptSegments,
                                        onOpenSource: open,
                                        textButton: true,
                                        showTime: true,
                                        recordingStart: widget.recordingStart,
                                      ),
                                    if (convId != null)
                                      InkWell(
                                        key: ValueKey('summary_add_todo_$rowKey'),
                                        borderRadius: OmiRadius.pillAll,
                                        onTap: () => addRecordingTask(
                                          context,
                                          conversationId: convId,
                                          lines: sources,
                                          initialDescription: row,
                                        ),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: HmColors.chipBg,
                                            borderRadius: OmiRadius.pillAll,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.add_task_rounded, size: 14, color: HmColors.text),
                                                const SizedBox(width: 4),
                                                Text(
                                                  zh ? '加待办' : 'Add to-do',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w500,
                                                    color: HmColors.text,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  /// A heading, or a heading-less section whose sources still need a control (it sits right-aligned).
  bool _hasHeaderRow(Section section) =>
      section.heading.trim().isNotEmpty ||
      (widget.onOpenSource != null &&
          ConversationSectionSourcesButton.resolve(section.sourceSegmentIds ?? [], widget.transcriptSegments).isNotEmpty);

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      final originalIndices = [
        for (final (index, section) in widget.originalSections.indexed)
          if (section.bodyMarkdown.trim().isNotEmpty) index,
      ];
      return SliverList.builder(
        itemCount: widget.sections.length,
        itemBuilder: (context, index) => _minutesCard(context, index, originalIndices[index]),
      );
    }
    return SliverMainAxisGroup(slivers: [
      for (var index = 0; index < widget.sections.length; index++) ...[
        if (_hasHeaderRow(widget.sections[index]))
          SliverToBoxAdapter(
            child: Padding(
              // conversationMarkdownHeaderPadding's 26pt above, less the touch target's own slack.
              padding: const EdgeInsets.only(top: 15),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
                child: Row(
                  children: [
                    // Double-tap-to-edit wraps only the heading text: a double-tap ancestor would
                    // hold the sources button's single taps in the gesture arena for 300ms.
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onDoubleTap: widget.onDoubleTap,
                        child: Semantics(
                          header: true,
                          child: Text(widget.sections[index].heading.trim(), style: OmiType.headline.copyWith(height: 1.3)),
                        ),
                      ),
                    ),
                    if (widget.onOpenSource != null)
                      Transform.translate(
                        // Align the glyph, not the touch target, with the prose's trailing edge.
                        offset: const Offset(OmiSpacing.xs, 0),
                        child: ConversationSectionSourcesButton(
                          key: ValueKey(Object.hash(index, Object.hashAll(widget.sections[index].sourceSegmentIds ?? []))),
                          heading: widget.sections[index].heading,
                          sourceIDs: widget.sections[index].sourceSegmentIds ?? [],
                          transcriptSegments: widget.transcriptSegments,
                          onOpenSource: widget.onOpenSource!,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ConversationMarkdownSliver(content: widget.sections[index].bodyMarkdown, onDoubleTap: widget.onDoubleTap),
        const SliverToBoxAdapter(child: SizedBox(height: OmiSpacing.sm)),
      ],
    ]);
  }
}

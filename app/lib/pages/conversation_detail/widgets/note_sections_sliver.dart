import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'package:omi/backend/schema/structured.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/note_citations.dart';
import 'conversation_section_sources.dart';
import 'conversation_markdown_widget.dart';
import 'recording_task.dart';

/// First-party notes retain section provenance; editing still addresses the complete summary.
///
/// Each heading is its own row so the section's sources control sits beside it instead of under
/// the prose. The row keeps the 44pt touch target with or without the control, so every heading
/// lines up the same whether or not its section has resolvable sources.
class NoteSectionsSliver extends StatelessWidget {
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

  Widget _minutesCard(BuildContext context, int index, int originalIndex) {
    final section = sections[index];
    final open = hasAudio ? onOpenSource : null;
    final fromSection = claims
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
    final knownIds = transcriptSegments.map((segment) => segment.id).toSet();
    final original = originalSections[originalIndex];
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
    return HmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasHeaderRow(section))
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (section.heading.trim().isNotEmpty)
                  GestureDetector(
                    onDoubleTap: onDoubleTap,
                    child: Text(section.heading, style: HmType.section),
                  ),
                if (open != null)
                  ConversationSectionSourcesButton(
                    heading: section.heading,
                    sourceIDs: originalSectionIds.isEmpty ? section.sourceSegmentIds ?? const [] : originalSectionIds,
                    transcriptSegments: transcriptSegments,
                    onOpenSource: open,
                    textButton: true,
                  ),
              ],
            ),
          for (final (position, row) in rows.indexed) ...[
            if (position > 0) Divider(color: HmColors.divider),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasPlainBulletList)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(end: OmiSpacing.sm, top: OmiSpacing.xxs),
                      child: Icon(Icons.circle, color: HmColors.steps, size: 6),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          onDoubleTap: onDoubleTap,
                          child: MarkdownBody(
                            data: row,
                            styleSheet: MarkdownStyleSheet(p: HmType.body.copyWith(height: 1.45)),
                          ),
                        ),
                        if (open != null && hasPlainBulletList)
                          _minutesSource(
                            context,
                            section.heading,
                            [
                              if (matchingRawBullets) ...rawBullets[position].sourceIDs,
                              ...sourceIds(claimsByRow[position] ?? const []),
                            ],
                            open,
                            row,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (open != null && !hasPlainBulletList)
            for (final claim in fromSection)
              if (section.bodyMarkdown.contains(claim.text))
                _minutesSource(context, claim.text, sourceIds([claim]), open, claim.text, showClaim: true),
        ],
      ),
    );
  }

  Widget _minutesSource(BuildContext context, String heading, List<String> ids, ValueChanged<String> open, String text,
      {bool showClaim = false}) {
    final sources = ConversationSectionSourcesButton.resolve(ids, transcriptSegments);
    if (sources.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showClaim) Text(text, style: HmType.secondary),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConversationSectionSourcesButton(
              heading: heading,
              sourceIDs: ids,
              transcriptSegments: transcriptSegments,
              onOpenSource: open,
              textButton: true,
              showTime: true,
              recordingStart: recordingStart,
            ),
            if (conversationId case final id?)
              OmiIconButton(
                label: context.l10n.addTask,
                icon: const Icon(Icons.add_task_rounded),
                onPressed: () =>
                    addRecordingTask(context, conversationId: id, lines: sources, initialDescription: text),
              ),
          ],
        ),
      ],
    );
  }

  /// A heading, or a heading-less section whose sources still need a control (it sits right-aligned).
  bool _hasHeaderRow(Section section) =>
      section.heading.trim().isNotEmpty ||
      (onOpenSource != null &&
          ConversationSectionSourcesButton.resolve(section.sourceSegmentIds ?? [], transcriptSegments).isNotEmpty);

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      final originalIndices = [
        for (final (index, section) in originalSections.indexed)
          if (section.bodyMarkdown.trim().isNotEmpty) index,
      ];
      return SliverList.builder(
        itemCount: sections.length,
        itemBuilder: (context, index) => _minutesCard(context, index, originalIndices[index]),
      );
    }
    return SliverMainAxisGroup(slivers: [
      for (var index = 0; index < sections.length; index++) ...[
        if (_hasHeaderRow(sections[index]))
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
                        onDoubleTap: onDoubleTap,
                        child: Semantics(
                          header: true,
                          child: Text(sections[index].heading.trim(), style: OmiType.headline.copyWith(height: 1.3)),
                        ),
                      ),
                    ),
                    if (onOpenSource != null)
                      Transform.translate(
                        // Align the glyph, not the touch target, with the prose's trailing edge.
                        offset: const Offset(OmiSpacing.xs, 0),
                        child: ConversationSectionSourcesButton(
                          key: ValueKey(Object.hash(index, Object.hashAll(sections[index].sourceSegmentIds ?? []))),
                          heading: sections[index].heading,
                          sourceIDs: sections[index].sourceSegmentIds ?? [],
                          transcriptSegments: transcriptSegments,
                          onOpenSource: onOpenSource!,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ConversationMarkdownSliver(content: sections[index].bodyMarkdown, onDoubleTap: onDoubleTap),
        const SliverToBoxAdapter(child: SizedBox(height: OmiSpacing.sm)),
      ],
    ]);
  }
}

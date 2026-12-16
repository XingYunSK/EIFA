import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/widgets/conversation_bottom_bar.dart' show ConversationTab;

List<String> graphMemoryIds(Map node) => (node['memory_ids'] as List?)?.whereType<String>().toSet().toList() ?? [];

typedef RecordingGraphSource = ({String conversationId, List<String> segmentIds});

List<RecordingGraphSource> graphRecordingSources(Map row) => [
      for (final source in (row['conversation_sources'] as List? ?? const []).whereType<Map>())
        (
          conversationId: source['conversation_id'] as String,
          segmentIds: (source['segment_ids'] as List).cast<String>(),
        )
    ];

class MemoryGraphSources extends StatelessWidget {
  const MemoryGraphSources({super.key, required this.title, required this.ids, this.recordings = const []});

  final String title;
  final List<String> ids;
  final List<RecordingGraphSource> recordings;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(leading: const OmiBackButton(), title: Text(title)),
        body: HmBackground(
          child: ListView(
            padding: const EdgeInsets.all(OmiSpacing.md),
            children: [
              for (final source in recordings)
                RecordingGraphSourceCard(key: ValueKey(source.conversationId), source: source),
              for (final id in ids) MemoryGraphSourceCard(key: ValueKey(id), id: id),
            ],
          ),
        ),
      );
}

Future<void> openGraphRecording(BuildContext context, String id, String? segmentId) async {
  try {
    final result = await getConversationByIdResult(id);
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false || !TickerMode.valuesOf(context).enabled) return;
    final item = result.item;
    if (!result.ok || item == null || item.id != id || item.isLocked) {
      OmiFeedback.error(context, context.l10n.failedTryAgain);
      return;
    }
    final segment = segmentId == null
        ? null
        : item.transcriptSegments
            .where(
              (line) =>
                  line.id == segmentId &&
                  line.start.isFinite &&
                  line.start >= 0 &&
                  line.end.isFinite &&
                  line.end > line.start,
            )
            .singleOrNull;
    if (segmentId != null && segment == null) {
      OmiFeedback.error(context, context.l10n.failedTryAgain);
      return;
    }
    await routeToPage(
      context,
      ConversationDetailPage(
        conversation: item,
        initialTab: segment == null ? null : ConversationTab.transcript,
        initialSegmentId: segment?.id,
        initialSeekStart: segment?.start,
        initialSeekEnd: segment?.end,
        stopAtInitialSeekEnd: segment != null,
      ),
    );
  } catch (_) {
    if (context.mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
  }
}

class RecordingGraphSourceCard extends StatefulWidget {
  const RecordingGraphSourceCard({
    super.key,
    required this.source,
    this.references = const {},
    this.compact = false,
    this.collapseTranscripts = false,
  });

  final RecordingGraphSource source;
  final Map<String, List<int>> references;
  final bool compact;
  final bool collapseTranscripts;

  @override
  State<RecordingGraphSourceCard> createState() => _RecordingGraphSourceCardState();
}

final _asrStutterPattern = RegExp(r'([\u4e00-\u9fffA-Za-z]{1,2}[，,、\s]{0,2})\1{3,}');

String _sanitizeTitle(String raw) {
  final cleaned = raw.replaceAllMapped(_asrStutterPattern, (m) => m.group(1)!).trim();
  return cleaned.isEmpty ? raw : cleaned;
}

class _RecordingGraphSourceCardState extends State<RecordingGraphSourceCard> {
  late var _recording = getConversationByIdResult(widget.source.conversationId);
  bool _opening = false;
  late bool _transcriptsVisible = !widget.collapseTranscripts;
  final Set<String> _expandedSegments = {};

  Future<void> _open(String? segment) async {
    if (_opening) return;
    setState(() => _opening = true);
    await openGraphRecording(context, widget.source.conversationId, segment);
    if (mounted) setState(() => _opening = false);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final body = FutureBuilder(
      future: _recording,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
              child: OmiSpinner(size: OmiSpinnerSize.small),
            ),
          );
        }
        final recording = snapshot.data?.item;
        if (recording == null ||
            snapshot.data?.ok != true ||
            recording.isLocked ||
            recording.id != widget.source.conversationId) {
          return TextButton(
            onPressed: () => setState(() => _recording = getConversationByIdResult(widget.source.conversationId)),
            child: Text(context.l10n.failedTryAgain),
          );
        }
        final segments =
            recording.transcriptSegments.where((row) => widget.source.segmentIds.contains(row.id)).toList();
        if (widget.compact) {
          final firstSegment = segments.firstOrNull;
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: HmColors.chipBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: _opening ? null : () => _open(null),
                  child: Row(
                    children: [
                      Icon(Icons.graphic_eq_rounded, size: 14, color: HmColors.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _sanitizeTitle(recording.structured.title),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HmType.caption.copyWith(
                            fontSize: 12,
                            color: HmColors.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (firstSegment != null)
                        InkResponse(
                          onTap: _opening ? null : () => _open(firstSegment.id),
                          radius: 16,
                          child: Icon(Icons.play_circle_outline_rounded, size: 18, color: HmColors.accent),
                        ),
                    ],
                  ),
                ),
                if (firstSegment != null) ...[
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: _opening ? null : () => _open(firstSegment.id),
                    child: Text.rich(
                      TextSpan(children: [
                        for (final ref in widget.references[firstSegment.id] ?? const <int>[])
                          TextSpan(
                            text: '[$ref] ',
                            style: const TextStyle(color: HmColors.textTertiary, fontWeight: FontWeight.w500),
                          ),
                        TextSpan(text: firstSegment.text),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: HmType.caption.copyWith(fontSize: 11.5, color: HmColors.textSecondary, height: 1.4),
                    ),
                  ),
                ],
              ],
            ),
          );
        }
        final displayTitle = _sanitizeTitle(recording.structured.title);
        final firstSegmentId = segments.firstOrNull?.id;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.graphic_eq_rounded, size: 16, color: HmColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: widget.collapseTranscripts && segments.isNotEmpty
                        ? () => setState(() => _transcriptsVisible = !_transcriptsVisible)
                        : (_opening ? null : () => _open(null)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: HmType.cardTitle.copyWith(fontSize: 14.5, height: 1.3),
                        ),
                        if (widget.collapseTranscripts && segments.isNotEmpty && !_transcriptsVisible)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              zh ? '${segments.length} 条原声片段 · 点击展开' : '${segments.length} excerpts · tap to expand',
                              style: HmType.caption.copyWith(color: HmColors.textTertiary, fontSize: 11.5),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: zh ? '听原声' : 'Play excerpt',
                  onPressed: _opening ? null : () => _open(firstSegmentId),
                  icon: Icon(Icons.play_circle_outline_rounded, color: HmColors.accent),
                  visualDensity: VisualDensity.compact,
                ),
                if (widget.collapseTranscripts && segments.isNotEmpty)
                  IconButton(
                    tooltip: _transcriptsVisible ? (zh ? '收起' : 'Collapse') : (zh ? '展开' : 'Expand'),
                    onPressed: () => setState(() => _transcriptsVisible = !_transcriptsVisible),
                    icon: Icon(
                      _transcriptsVisible ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: HmColors.textTertiary,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (_transcriptsVisible && segments.isNotEmpty) const SizedBox(height: 6),
            if (_transcriptsVisible)
              for (final row in segments)
                Builder(
                  builder: (context) {
                    final isLong = row.text.length > 120;
                    final isExpanded = _expandedSegments.contains(row.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            onTap: _opening ? null : () => _open(row.id),
                            borderRadius: BorderRadius.circular(10),
                            child: Text.rich(
                              TextSpan(children: [
                                for (final ref in widget.references[row.id] ?? const <int>[])
                                  TextSpan(
                                    text: '[$ref] ',
                                    style: const TextStyle(color: HmColors.textTertiary, fontWeight: FontWeight.w500),
                                  ),
                                TextSpan(text: row.text),
                              ]),
                              maxLines: isLong && !isExpanded ? 4 : null,
                              overflow: isLong && !isExpanded ? TextOverflow.ellipsis : null,
                              style: HmType.secondary.copyWith(fontSize: 13, height: 1.5),
                            ),
                          ),
                        if (isLong)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: GestureDetector(
                              onTap: () => setState(() {
                                if (isExpanded) {
                                  _expandedSegments.remove(row.id);
                                } else {
                                  _expandedSegments.add(row.id);
                                }
                              }),
                              child: Text(
                                isExpanded
                                    ? (zh ? '收起转写 ▲' : 'Show less ▲')
                                    : (zh ? '展开完整转写 ▼' : 'Expand transcript ▼'),
                                style: HmType.caption.copyWith(
                                  color: HmColors.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
    if (widget.compact) return body;
    return Padding(
      padding: const EdgeInsets.only(bottom: OmiSpacing.sm),
      child: HmCard(child: body),
    );
  }
}

class MemoryGraphSourceCard extends StatefulWidget {
  const MemoryGraphSourceCard({super.key, required this.id});

  final String id;

  @override
  State<MemoryGraphSourceCard> createState() => _SourceCardState();
}

class _SourceCardState extends State<MemoryGraphSourceCard> {
  late Future<Map<String, dynamic>> _source = KnowledgeGraphApi.getMemorySource(widget.id);
  bool _opening = false;

  Future<void> _open(String id, String? segmentId) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await openGraphRecording(context, id, segmentId);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return FutureBuilder(
      future: _source,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.only(bottom: OmiSpacing.sm),
            child: HmCard(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                  child: OmiSpinner(size: OmiSpinnerSize.small),
                ),
              ),
            ),
          );
        }
        if (snapshot.hasError) {
          return HmCard(
            child: Row(
              children: [
                Expanded(child: Text(l10n.failedTryAgain)),
                TextButton(
                  onPressed: () => setState(() => _source = KnowledgeGraphApi.getMemorySource(widget.id)),
                  child: Text(l10n.tryAgain),
                ),
              ],
            ),
          );
        }
        final source = snapshot.requireData;
        final content = source['content'] as String;
        final evidence = (source['evidence'] as List).cast<Map<String, dynamic>>();
        return Padding(
          padding: const EdgeInsets.only(bottom: OmiSpacing.sm),
          child: HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(content, style: HmType.secondary),
                Wrap(children: [
                  TextButton(
                    onPressed: () => OmiClipboard.copy(context, content, what: context.l10n.memories),
                    child: Text(MaterialLocalizations.of(context).copyButtonLabel),
                  ),
                  if (evidence.length == 1)
                    TextButton(
                      onPressed: () => routeToPage(
                        context,
                        ChatPage(
                          standalone: true,
                          standaloneTitle: AppBrand.name,
                          initialDraft: zh ? '结合这个记忆：$content' : 'About this memory: $content',
                          initialChatContext: ChatPageContext(
                            type: 'conversation',
                            id: evidence.single['conversation_id'] as String,
                            title: zh ? '关联录音' : 'Source recording',
                          ),
                        ),
                      ),
                      child: Text(zh ? '问问 Hollamuse' : 'Ask Hollamuse'),
                    ),
                ]),
                for (final (index, item) in evidence.indexed)
                  Wrap(children: [
                    TextButton.icon(
                      onPressed: _opening ? null : () => _open(item['conversation_id'] as String, null),
                      icon: const Icon(Icons.graphic_eq_rounded),
                      label: Text(zh ? '关联录音 ${index + 1}' : 'Recording ${index + 1}'),
                    ),
                    for (final (i, segment) in (item['segment_ids'] as List).cast<String>().indexed)
                      TextButton(
                        onPressed: _opening ? null : () => _open(item['conversation_id'] as String, segment),
                        child: Text(zh ? '听片段 ${i + 1}' : 'Play excerpt ${i + 1}'),
                      ),
                  ]),
              ],
            ),
          ),
        );
      },
    );
  }
}

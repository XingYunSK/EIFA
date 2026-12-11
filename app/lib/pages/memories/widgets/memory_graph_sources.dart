import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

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

Future<void> _openGraphRecording(BuildContext context, String id, String? segmentId) async {
  try {
    final result = await getConversationByIdResult(id);
    if (!context.mounted) return;
    final item = result.item;
    if (!result.ok || item == null || item.isLocked) {
      OmiFeedback.error(context, context.l10n.failedTryAgain);
      return;
    }
    final segment = item.transcriptSegments.where((line) => line.id == segmentId && line.end > line.start).firstOrNull;
    if (segmentId != null && segment == null) {
      OmiFeedback.error(context, context.l10n.failedTryAgain);
      return;
    }
    await routeToPage(
      context,
      ConversationDetailPage(
        conversation: item,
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
  const RecordingGraphSourceCard({super.key, required this.source});

  final RecordingGraphSource source;

  @override
  State<RecordingGraphSourceCard> createState() => _RecordingGraphSourceCardState();
}

class _RecordingGraphSourceCardState extends State<RecordingGraphSourceCard> {
  late var _recording = getConversationByIdResult(widget.source.conversationId);
  bool _opening = false;

  Future<void> _open(String? segment) async {
    if (_opening) return;
    setState(() => _opening = true);
    await _openGraphRecording(context, widget.source.conversationId, segment);
    if (mounted) setState(() => _opening = false);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Padding(
      padding: const EdgeInsets.only(bottom: OmiSpacing.sm),
      child: HmCard(
        child: FutureBuilder(
          future: _recording,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
            final recording = snapshot.data?.item;
            if (recording == null || snapshot.data?.ok != true || recording.isLocked) {
              return TextButton(
                onPressed: () => setState(() => _recording = getConversationByIdResult(widget.source.conversationId)),
                child: Text(context.l10n.failedTryAgain),
              );
            }
            final segments = recording.transcriptSegments.where((row) => widget.source.segmentIds.contains(row.id));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextButton.icon(
                  onPressed: _opening ? null : () => _open(null),
                  icon: const Icon(Icons.graphic_eq_rounded),
                  label: Text(recording.structured.title),
                ),
                for (final row in segments)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.text, style: HmType.secondary),
                    trailing: IconButton(
                      tooltip: zh ? '听原声' : 'Play excerpt',
                      onPressed: _opening ? null : () => _open(row.id),
                      icon: const Icon(Icons.play_circle_outline_rounded),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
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
      await _openGraphRecording(context, id, segmentId);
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
        if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (snapshot.hasError) {
          return HmCard(
            child: Row(
              children: [
                Expanded(child: Text(l10n.failedTryAgain)),
                TextButton(
                  onPressed: () => setState(() => _source = KnowledgeGraphApi.getMemorySource(widget.id)),
                  child: Text(l10n.retry),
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

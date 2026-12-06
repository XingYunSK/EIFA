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

class MemoryGraphSources extends StatelessWidget {
  const MemoryGraphSources({super.key, required this.title, required this.ids});

  final String title;
  final List<String> ids;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(leading: const OmiBackButton(), title: Text(title)),
        body: HmBackground(
          child: ListView.builder(
            padding: const EdgeInsets.all(OmiSpacing.md),
            itemCount: ids.length,
            itemBuilder: (context, index) => MemoryGraphSourceCard(key: ValueKey(ids[index]), id: ids[index]),
          ),
        ),
      );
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
      final result = await getConversationByIdResult(id);
      if (!mounted) return;
      final item = result.item;
      if (!result.ok || item == null || item.isLocked) {
        OmiFeedback.error(context, context.l10n.failedTryAgain);
        return;
      }
      final segment =
          item.transcriptSegments.where((line) => line.id == segmentId && line.end > line.start).firstOrNull;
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
      if (mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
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

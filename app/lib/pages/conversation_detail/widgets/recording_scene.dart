import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

class RecordingScene extends StatefulWidget {
  const RecordingScene({super.key, required this.conversation});

  final ServerConversation conversation;

  @override
  State<RecordingScene> createState() => _RecordingSceneState();
}

class _RecordingSceneState extends State<RecordingScene> {
  late var _scene = getConversationScene(widget.conversation.id);
  bool _saving = false;

  Future<void> _edit(String? label, String fieldLabel) async {
    var draft = label ?? '';
    final edited = await showDialog<String>(
      context: context,
      builder: (context) => OmiDialogCard(
        title: fieldLabel,
        content: TextFormField(initialValue: draft, autofocus: true, maxLength: 160, onChanged: (value) => draft = value),
        actions: [
          OmiDialogAction(label: context.l10n.cancel, onPressed: () => Navigator.pop(context)),
          OmiDialogAction(label: context.l10n.save, isDefault: true, onPressed: () => Navigator.pop(context, draft.trim())),
        ],
      ),
    );
    if (!mounted || edited == null || edited == (label ?? '')) return;
    setState(() => _saving = true);
    try {
      if (!await updateConversationScene(widget.conversation.id, edited)) throw StateError('Scene update failed');
      if (mounted) setState(() => _scene = getConversationScene(widget.conversation.id));
    } catch (_) {
      if (mounted) OmiFeedback.error(context, context.l10n.somethingWentWrong);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final sceneTitle = chinese ? '录音场景' : 'Recording scene';
    final editTitle = chinese ? '修改场景' : 'Edit scene';
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: OmiSpacing.md),
      child: FutureBuilder(
        future: _scene,
        builder: (context, snapshot) {
          final scene = snapshot.data;
          final label = scene?.label ?? widget.conversation.geolocation?.address;
          final geolocation = widget.conversation.geolocation;
          final hasCoordinates = geolocation?.latitude != null && geolocation?.longitude != null;
          final locationText = label ??
              (hasCoordinates
                  ? (chinese ? '已定位，暂无地址' : 'Located, address unavailable')
                  : (chinese ? '未获取录音位置' : 'Recording location unavailable'));
          final memories = scene?.memories ?? const [];
          return HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(sceneTitle, style: HmType.cardTitle),
                const SizedBox(height: OmiSpacing.sm),
                ClipRRect(
                  borderRadius: OmiRadius.mdAll,
                  child: Image.asset(
                    'assets/images/hollamuse-scene-map.jpg',
                    height: 124,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                ),
                if (snapshot.connectionState == ConnectionState.waiting || _saving) const LinearProgressIndicator(),
                if (snapshot.hasError)
                  TextButton(
                    onPressed: () => setState(() => _scene = getConversationScene(widget.conversation.id)),
                    child: Text(l10n.retry),
                  )
                else if (snapshot.connectionState == ConnectionState.done)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(locationText, style: HmType.secondary),
                    subtitle: hasCoordinates && label == null
                        ? Text(
                            '${geolocation!.latitude!.toStringAsFixed(5)}, ${geolocation.longitude!.toStringAsFixed(5)}',
                            style: HmType.caption,
                          )
                        : null,
                    trailing:
                        TextButton(onPressed: _saving ? null : () => _edit(label, editTitle), child: Text(editTitle)),
                  ),
                if (memories.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(chinese ? '已保存到记忆星云' : 'Saved to Memory', style: HmType.secondary),
                    children: [
                      for (final memory in memories)
                        ListTile(
                          key: ValueKey(memory.id),
                          contentPadding: EdgeInsets.zero,
                          title: Text(memory.content, style: HmType.secondary),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => routeToPage(
                            context,
                            MemoryGraphSources(title: l10n.memories, ids: [memory.id]),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

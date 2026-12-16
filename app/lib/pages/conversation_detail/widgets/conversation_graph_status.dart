import 'dart:async';

import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

Future<void> showConversationGraphStatus(BuildContext context, String conversationId) async {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  await showOmiSheet<void>(
    context: context,
    title: zh ? '本条录音图谱' : 'Recording graph',
    builder: (_) => _ConversationGraphStatus(conversationId: conversationId),
  );
}

class _ConversationGraphStatus extends StatefulWidget {
  const _ConversationGraphStatus({required this.conversationId});

  final String conversationId;

  @override
  State<_ConversationGraphStatus> createState() => _ConversationGraphStatusState();
}

class _ConversationGraphStatusState extends State<_ConversationGraphStatus> {
  String? _status;
  Timer? _poll;
  bool _busy = true;
  bool _error = false;

  bool get _pending => _status == 'queued' || _status == 'processing';

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _read({bool enqueue = false}) async {
    _poll?.cancel();
    if (enqueue || _error) {
      setState(() {
        _busy = true;
        _error = false;
      });
    }
    try {
      final status = await KnowledgeGraphApi.recordingGraphStatus(widget.conversationId, enqueue: enqueue);
      if (!mounted) return;
      setState(() => _status = status);
      if (_pending) _poll = Timer(const Duration(seconds: 4), _read);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _copy(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  @override
  Widget build(BuildContext context) {
    final state = _error
        ? _copy('暂时无法读取或提交图谱任务，请重试。', 'Could not reach the graph service. Try again.')
        : switch (_status) {
            'queued' => _copy('图谱任务已排队。', 'Graph generation is queued.'),
            'processing' =>
              _copy('正在从逐字稿生成图谱，可以先关闭此页。', 'Building the graph from the transcript. You can close this sheet.'),
            'completed' => _copy('图谱已更新，可到记忆星云查看。', 'Graph updated. View it in the Knowledge Graph.'),
            'empty' => _copy('处理完成，未找到可展示的实体或关系。', 'Finished. No graph entities or relationships were found.'),
            'failed' => _copy('图谱生成失败，可以重试。', 'Graph generation failed. Try again.'),
            'not_started' => _copy('这条录音还没有生成图谱。', 'This recording has not been processed for the graph.'),
            _ => context.l10n.loadingKnowledgeGraph,
          };
    return Padding(
      padding: const EdgeInsets.only(bottom: OmiSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: OmiSpacing.xs),
          Text(state, style: HmType.secondary),
          const SizedBox(height: OmiSpacing.md),
          if (_busy || (_pending && !_error))
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                child: OmiSpinner(size: OmiSpinnerSize.small),
              ),
            )
          else
            OmiButton.secondary(
              label: _error || _status == 'failed' ? context.l10n.tryAgain : _copy('重建本条图谱', 'Rebuild recording graph'),
              onPressed: () => _read(enqueue: !_error),
            ),
        ],
      ),
    );
  }
}

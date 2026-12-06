import 'dart:async';

import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

class ChatRecordingPicker extends StatefulWidget {
  const ChatRecordingPicker({super.key});

  @override
  State<ChatRecordingPicker> createState() => _ChatRecordingPickerState();
}

class _ChatRecordingPickerState extends State<ChatRecordingPicker> {
  static const _pageSize = 30;
  final _owner = SharedPreferencesUtil().uid;
  final _items = <String, ServerConversation>{};
  Timer? _debounce;
  String _query = '';
  int _revision = 0;
  int _page = 1;
  int _offset = 0;
  bool _loading = true;
  bool _failed = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String value) {
    final query = value.trim();
    if (query == _query) return;
    _debounce?.cancel();
    setState(() {
      _revision++;
      _query = query;
      _page = 1;
      _offset = 0;
      _items.clear();
      _loading = true;
      _failed = false;
      _hasMore = false;
    });
    _debounce = Timer(const Duration(milliseconds: 300), () => unawaited(_load()));
  }

  Future<void> _load() async {
    final revision = _revision;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final List<ServerConversation> items;
      final bool hasMore;
      if (_query.isEmpty) {
        final result = await getConversationsResult(
          limit: _pageSize,
          offset: _offset,
          statuses: const [ConversationStatus.completed],
        );
        if (!result.ok) throw StateError('Recording list request failed');
        items = result.items;
        hasMore = items.length == _pageSize || (result.truncated && items.isNotEmpty);
      } else {
        final result =
            await searchConversationsServerResult(_query, page: _page, limit: _pageSize, includeDiscarded: false);
        if (!result.isSuccess) throw StateError('Recording search request failed');
        items = result.items;
        hasMore = result.currentPage < result.totalPages;
      }
      if (!mounted || revision != _revision) return;
      setState(() {
        if (_owner != SharedPreferencesUtil().uid) {
          _items.clear();
          _hasMore = false;
          _failed = true;
        } else {
          for (final item in items) {
            if (item.status == ConversationStatus.completed && !item.isLocked && !item.isHiddenFromDefaultList) {
              _items[item.id] = item;
            }
          }
          _offset += items.length;
          _page++;
          _hasMore = hasMore;
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final date = OmiDateFormat.of(context);
    return FractionallySizedBox(
      heightFactor: .85,
      child: Column(
        children: [
          OmiSearchField(placeholder: l10n.searchConversations, onChanged: _search),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                for (final item in _items.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.graphic_eq_rounded),
                    title: Text(item.structured.title.isEmpty ? l10n.untitledConversation : item.structured.title),
                    subtitle: Text(date.dateTime(item.occurredAt.toLocal())),
                    onTap: () {
                      if (_owner == SharedPreferencesUtil().uid) Navigator.of(context).pop(item);
                    },
                  ),
                if (_loading)
                  const OmiLoadingState()
                else if (_failed)
                  OmiErrorState(message: l10n.somethingWentWrong, onRetry: _load)
                else if (_hasMore)
                  Center(child: OmiButton.secondary(label: l10n.showMore, onPressed: _load))
                else if (_items.isEmpty)
                  OmiEmptyState(
                      icon: Icons.graphic_eq_rounded, title: _query.isEmpty ? l10n.noRecordings : l10n.noResultsFound),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

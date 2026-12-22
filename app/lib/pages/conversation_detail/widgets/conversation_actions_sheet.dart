import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

/// One flat row item inside [ConversationActionsSheet].
class ConversationActionItem {
  const ConversationActionItem({
    this.key,
    required this.title,
    this.subtitle,
    this.trailingText,
    required this.icon,
    this.destructive = false,
    this.onTap,
  });

  final Key? key;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Widget icon;
  final bool destructive;
  final VoidCallback? onTap;
}

/// Opens a minimalist, borderless flat menu sheet and returns the selected callback after the sheet
/// pops so follow-up sheets and focus requests run cleanly on the parent context.
Future<VoidCallback?> showConversationDetailActionsSheet({
  required BuildContext context,
  required List<ConversationActionItem> primaryActions,
  List<ConversationActionItem> moreActions = const [],
  String moreLabel = 'More',
  ConversationActionItem? destructiveAction,
}) {
  return showOmiSheet<VoidCallback>(
    context: context,
    title: null,
    showCloseButton: false,
    padding: EdgeInsets.zero,
    builder: (sheetContext) => ConversationActionsSheet(
      primaryActions: primaryActions,
      moreActions: moreActions,
      moreLabel: moreLabel,
      destructiveAction: destructiveAction,
      onSelect: (action) => Navigator.pop(sheetContext, action),
    ),
  );
}

/// Borderless flat action menu with an optional single collapsible "More" section and an optional
/// destructive footer row.
class ConversationActionsSheet extends StatefulWidget {
  const ConversationActionsSheet({
    super.key,
    required this.primaryActions,
    this.moreActions = const [],
    this.moreLabel = 'More',
    this.destructiveAction,
    required this.onSelect,
  });

  final List<ConversationActionItem> primaryActions;
  final List<ConversationActionItem> moreActions;
  final String moreLabel;
  final ConversationActionItem? destructiveAction;
  final ValueChanged<VoidCallback> onSelect;

  @override
  State<ConversationActionsSheet> createState() => _ConversationActionsSheetState();
}

class _ConversationActionsSheetState extends State<ConversationActionsSheet> {
  bool _moreExpanded = false;

  void _toggleMore() {
    HapticFeedback.selectionClick();
    setState(() => _moreExpanded = !_moreExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < widget.primaryActions.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 0.5, indent: 56, color: HmColors.divider),
                _buildRow(widget.primaryActions[i]),
              ],
              if (widget.moreActions.isNotEmpty) ...[
                if (widget.primaryActions.isNotEmpty) Divider(height: 1, thickness: 0.5, color: HmColors.divider),
                _buildMoreToggle(),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _moreExpanded
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < widget.moreActions.length; i++) ...[
                              Divider(height: 1, thickness: 0.5, indent: 56, color: HmColors.divider),
                              _buildRow(widget.moreActions[i]),
                            ],
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
              ],
              if (widget.destructiveAction != null) ...[
                if (widget.primaryActions.isNotEmpty || widget.moreActions.isNotEmpty)
                  Container(height: 6, color: HmColors.divider.withValues(alpha: 0.45)),
                _buildRow(widget.destructiveAction!, minHeight: 48),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMoreToggle() {
    return Semantics(
      button: true,
      expanded: _moreExpanded,
      child: InkWell(
        key: const Key('conversation_actions_more_toggle'),
        onTap: _toggleMore,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Center(
                    child: Icon(Icons.more_horiz_rounded, size: 19, color: HmColors.textSecondary),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    widget.moreLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: HmColors.textSecondary),
                  ),
                ),
                AnimatedRotation(
                  turns: _moreExpanded ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: HmColors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(ConversationActionItem item, {double minHeight = 46}) {
    final enabled = item.onTap != null;
    final titleColor = item.destructive ? HmColors.danger : HmColors.text;

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: InkWell(
        key: item.key,
        onTap: enabled ? () => widget.onSelect(item.onTap!) : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(size: 18, color: titleColor),
                      child: item.icon,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w400,
                          color: titleColor,
                        ),
                      ),
                      if (item.subtitle != null && item.subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          item.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: HmColors.textTertiary),
                        ),
                      ],
                    ],
                  ),
                ),
                if (item.trailingText != null && item.trailingText!.trim().isNotEmpty) ...[
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      item.trailingText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, color: HmColors.textTertiary),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

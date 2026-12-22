import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

/// A top-row quick action inside [ConversationActionsSheet].
class ConversationQuickAction {
  const ConversationQuickAction({
    this.key,
    required this.label,
    required this.icon,
    this.iconColor,
    this.active = false,
    this.onTap,
  });

  final Key? key;
  final String label;
  final IconData icon;
  final Color? iconColor;
  final bool active;
  final VoidCallback? onTap;
}

/// One row item inside a collapsible [ConversationActionSection] or the destructive footer.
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

/// A categorized, collapsible group of [ConversationActionItem] entries.
class ConversationActionSection {
  const ConversationActionSection({
    required this.id,
    required this.title,
    required this.icon,
    this.iconColor,
    this.initiallyExpanded = false,
    required this.items,
  });

  final String id;
  final String title;
  final IconData icon;
  final Color? iconColor;
  final bool initiallyExpanded;
  final List<ConversationActionItem> items;
}

/// Opens the categorized, collapsible conversation actions sheet and returns the selected callback
/// after the sheet route pops so follow-up sheets and focus requests run on the parent context.
Future<VoidCallback?> showConversationDetailActionsSheet({
  required BuildContext context,
  required String title,
  required List<ConversationQuickAction> quickActions,
  required List<ConversationActionSection> sections,
  ConversationActionItem? destructiveAction,
}) {
  return showOmiSheet<VoidCallback>(
    context: context,
    title: title,
    padding: EdgeInsets.zero,
    builder: (sheetContext) => ConversationActionsSheet(
      quickActions: quickActions,
      sections: sections,
      destructiveAction: destructiveAction,
      onSelect: (action) => Navigator.pop(sheetContext, action),
    ),
  );
}

/// Bottom-sheet body showing top quick actions, collapsible category cards, and an optional
/// destructive footer action.
class ConversationActionsSheet extends StatefulWidget {
  const ConversationActionsSheet({
    super.key,
    required this.quickActions,
    required this.sections,
    this.destructiveAction,
    required this.onSelect,
  });

  final List<ConversationQuickAction> quickActions;
  final List<ConversationActionSection> sections;
  final ConversationActionItem? destructiveAction;
  final ValueChanged<VoidCallback> onSelect;

  @override
  State<ConversationActionsSheet> createState() => _ConversationActionsSheetState();
}

class _ConversationActionsSheetState extends State<ConversationActionsSheet> {
  late final Set<String> _expandedIds;

  @override
  void initState() {
    super.initState();
    _expandedIds = {
      for (final section in widget.sections)
        if (section.initiallyExpanded) section.id,
    };
  }

  void _toggleSection(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_expandedIds.remove(id)) {
        _expandedIds.add(id);
      }
    });
  }

  Color get _cardFill => HmColors.isDark ? OmiColors.surface2 : const Color(0xFFF6F7FB);

  Color get _destructiveFill => HmColors.isDark ? OmiColors.dangerSurface : const Color(0xFFFFF3F2);

  @override
  Widget build(BuildContext context) {
    final visibleSections = widget.sections.where((section) => section.items.isNotEmpty).toList();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.md, OmiSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.quickActions.isNotEmpty) ...[
                _buildQuickActionsRow(widget.quickActions),
                if (visibleSections.isNotEmpty || widget.destructiveAction != null) const SizedBox(height: 12),
              ],
              for (var i = 0; i < visibleSections.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _buildSectionCard(visibleSections[i]),
              ],
              if (widget.destructiveAction != null) ...[
                const SizedBox(height: 12),
                _buildDestructiveCard(widget.destructiveAction!),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionsRow(List<ConversationQuickAction> actions) {
    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _buildQuickActionTile(actions[i])),
        ],
      ],
    );
  }

  Widget _buildQuickActionTile(ConversationQuickAction action) {
    final enabled = action.onTap != null;
    final fill = action.active ? HmColors.primarySoft : _cardFill;
    final borderColor = action.active ? HmColors.primary.withValues(alpha: 0.25) : HmColors.cardBorder;
    final iconColor = action.iconColor ?? (action.active ? HmColors.primary : HmColors.text);

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: action.key,
          onTap: enabled ? () => widget.onSelect(action.onTap!) : null,
          child: SizedBox(
            height: 60,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(action.icon, size: 20, color: iconColor),
                  const SizedBox(height: 5),
                  Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: action.active ? HmColors.primary : HmColors.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionCard(ConversationActionSection section) {
    final expanded = _expandedIds.contains(section.id);
    final preview = section.items.take(3).map((item) => item.title).join(' · ');

    return Material(
      color: _cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: HmColors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              key: Key('conversation_actions_section_${section.id}'),
              onTap: () => _toggleSection(section.id),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 42),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(section.icon, size: 17, color: section.iconColor ?? HmColors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              section.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: HmColors.textSecondary,
                              ),
                            ),
                            if (!expanded && preview.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: HmColors.textTertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: HmColors.chipBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${section.items.length}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: HmColors.textTertiary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0.0,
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
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Divider(height: 1, thickness: 1, color: HmColors.divider),
                      for (var i = 0; i < section.items.length; i++) ...[
                        if (i > 0) Divider(height: 1, thickness: 1, indent: 44, color: HmColors.divider),
                        _buildItemRow(section.items[i]),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildItemRow(ConversationActionItem item) {
    final enabled = item.onTap != null;
    final titleColor = item.destructive ? HmColors.danger : HmColors.text;

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: InkWell(
        key: item.key,
        onTap: enabled ? () => widget.onSelect(item.onTap!) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Center(
                    child: IconTheme(
                      data: IconThemeData(size: 17, color: titleColor),
                      child: item.icon,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, color: titleColor),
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
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      item.trailingText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: HmColors.textTertiary),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, size: 18, color: HmColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDestructiveCard(ConversationActionItem item) {
    final enabled = item.onTap != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Material(
        color: _destructiveFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: HmColors.danger.withValues(alpha: 0.16)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: item.key,
          onTap: enabled ? () => widget.onSelect(item.onTap!) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconTheme(
                    data: const IconThemeData(size: 17, color: HmColors.danger),
                    child: item.icon,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: HmColors.danger,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

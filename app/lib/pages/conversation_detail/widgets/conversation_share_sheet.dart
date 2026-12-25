import 'package:flutter/material.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

/// A primary visual share option tile in [ConversationShareSheet].
class ConversationShareTile {
  const ConversationShareTile({
    this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    this.onTap,
  });

  final Key? key;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback? onTap;
}

/// A compact flat copy/export row in [ConversationShareSheet].
class ConversationShareRow {
  const ConversationShareRow({
    this.key,
    required this.title,
    required this.icon,
    this.onTap,
  });

  final Key? key;
  final String title;
  final IconData icon;
  final VoidCallback? onTap;
}

/// Shows the polished, content-hugging unified Share sheet and returns the selected callback after
/// popping so follow-up sheets/dialogs run cleanly on the parent context.
Future<VoidCallback?> showConversationShareSheet({
  required BuildContext context,
  required String title,
  required String conversationTitle,
  required String metadataText,
  String? visibilityLabel,
  required List<ConversationShareTile> primaryTiles,
  List<ConversationShareRow> secondaryRows = const [],
}) {
  return showOmiSheet<VoidCallback>(
    context: context,
    title: title,
    padding: EdgeInsets.zero,
    builder: (sheetContext) => ConversationShareSheet(
      conversationTitle: conversationTitle,
      metadataText: metadataText,
      visibilityLabel: visibilityLabel,
      primaryTiles: primaryTiles,
      secondaryRows: secondaryRows,
      onSelect: (action) => Navigator.pop(sheetContext, action),
    ),
  );
}

/// Body of the unified conversation share sheet.
class ConversationShareSheet extends StatelessWidget {
  const ConversationShareSheet({
    super.key,
    required this.conversationTitle,
    required this.metadataText,
    this.visibilityLabel,
    required this.primaryTiles,
    this.secondaryRows = const [],
    required this.onSelect,
  });

  final String conversationTitle;
  final String metadataText;
  final String? visibilityLabel;
  final List<ConversationShareTile> primaryTiles;
  final List<ConversationShareRow> secondaryRows;
  final ValueChanged<VoidCallback> onSelect;

  Color get _surfaceFill => HmColors.isDark ? OmiColors.surface2 : const Color(0xFFF5F7FB);

  @override
  Widget build(BuildContext context) {
    final displayTitle = conversationTitle.trim();
    final hasVisibility = visibilityLabel != null && visibilityLabel!.trim().isNotEmpty;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.md, OmiSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _surfaceFill,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (displayTitle.isNotEmpty) ...[
                    Text(
                      displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        color: HmColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          metadataText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: HmColors.textSecondary),
                        ),
                      ),
                      if (hasVisibility) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: HmColors.chipBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            visibilityLabel!,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: HmColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (primaryTiles.isNotEmpty) ...[
              const SizedBox(height: 12),
              if (primaryTiles.length == 4)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _buildPrimaryTile(primaryTiles[0])),
                        const SizedBox(width: 10),
                        Expanded(child: _buildPrimaryTile(primaryTiles[1])),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _buildPrimaryTile(primaryTiles[2])),
                        const SizedBox(width: 10),
                        Expanded(child: _buildPrimaryTile(primaryTiles[3])),
                      ],
                    ),
                  ],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < primaryTiles.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(child: _buildPrimaryTile(primaryTiles[i])),
                    ],
                  ],
                ),
            ],
            if (secondaryRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              Divider(height: 1, thickness: 0.5, color: HmColors.divider),
              const SizedBox(height: 4),
              for (var i = 0; i < secondaryRows.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 0.5, indent: 36, color: HmColors.divider),
                _buildSecondaryRow(secondaryRows[i]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryTile(ConversationShareTile tile) {
    final enabled = tile.onTap != null;
    final badgeBg = tile.accentColor.withValues(alpha: HmColors.isDark ? 0.20 : 0.12);

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Material(
        color: _surfaceFill,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: tile.key,
          onTap: enabled ? () => onSelect(tile.onTap!) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: badgeBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(tile.icon, size: 20, color: tile.accentColor),
                ),
                const SizedBox(height: 8),
                Text(
                  tile.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: HmColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tile.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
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

  Widget _buildSecondaryRow(ConversationShareRow row) {
    final enabled = row.onTap != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: InkWell(
        key: row.key,
        borderRadius: BorderRadius.circular(10),
        onTap: enabled ? () => onSelect(row.onTap!) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Row(
              children: [
                Icon(row.icon, size: 18, color: HmColors.textSecondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    row.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: HmColors.text),
                  ),
                ),
                const Icon(Icons.content_copy_rounded, size: 15, color: HmColors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

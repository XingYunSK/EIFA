import 'package:flutter/material.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_chip.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_header.dart';
import 'package:omi/pages/conversations/conversation_action_analytics.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Summary and Transcript under the title and its chips (Omi v8 `.ctabs`): 15/600 labels 22 pt
/// apart at the leading edge, the open one in the primary ink with a 2 pt underline sitting on a hairline,
/// the other in the tertiary ink. Swiping the pages below moves the underline with them. A shared
/// conversation says so at the trailing end, which opens [ConversationVisibilitySheet]; a private one
/// (the default) shows nothing there, and Visibility stays in the ⋯ menu.
class ConversationDetailTabs extends StatelessWidget {
  const ConversationDetailTabs({
    super.key,
    required this.controller,
    required this.onTap,
    this.showVisibility = true,
    this.segmented = false,
    this.showTranscript = true,
    this.showTasks = false,
  });

  /// Index 0 is Summary, 1 is Transcript.
  final TabController controller;

  /// A tab was tapped (not swiped to).
  final ValueChanged<int> onTap;

  /// The saved conversation's "Shared" label; a live episode has no saved conversation to share yet.
  final bool showVisibility;
  final bool segmented;
  final bool showTranscript;
  final bool showTasks;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final zh = showTasks && Localizations.localeOf(context).languageCode == 'zh';
    final style =
        (segmented && showTasks ? HmType.unit : OmiType.subhead).copyWith(fontWeight: FontWeight.w600, height: 1.4);
    if (segmented) {
      if (!showTranscript) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
          child: Row(
            children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: HmColors.track, borderRadius: OmiRadius.mdAll),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.sm),
                      child: Center(
                        child: Text(
                          l10n.summaryAndHighlights,
                          style: style,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (showVisibility) const _VisibilityLabel(),
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: HmColors.segmentedTrack,
                  borderRadius: OmiRadius.pillAll,
                  border: Border.all(color: HmColors.glassBorder, width: 1),
                  boxShadow: HmColors.cardShadowForTheme,
                ),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.6,
                  child: TabBar(
                    controller: controller,
                    indicatorSize: TabBarIndicatorSize.tab,
                    indicator: BoxDecoration(
                      color: HmColors.text,
                      borderRadius: OmiRadius.pillAll,
                    ),
                    indicatorPadding: const EdgeInsets.all(4),
                    labelPadding: showTasks ? const EdgeInsets.symmetric(horizontal: OmiSpacing.xxs) : null,
                    dividerHeight: 0,
                    labelColor: HmColors.card,
                    unselectedLabelColor: HmColors.textSecondary,
                    labelStyle: style.copyWith(fontSize: showTasks ? 12 : style.fontSize),
                    unselectedLabelStyle: style.copyWith(fontSize: showTasks ? 12 : style.fontSize),
                    onTap: (index) {
                      OmiHaptics.selection();
                      onTap(index);
                    },
                    tabs: [
                      Tab(
                        key: const Key('conversation_tab_summary'),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Center(
                            child: Text(
                              zh ? 'AI 分析' : (showTasks ? l10n.summary : l10n.summaryAndHighlights),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      Tab(
                        key: const Key('conversation_tab_transcript'),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Center(
                            child: Text(
                              zh ? '原声转写' : l10n.transcript,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      if (showTasks)
                        Tab(
                          key: const Key('conversation_tab_tasks'),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Center(
                              child: Text(
                                zh ? '行动项' : l10n.tasks,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (showVisibility) const _VisibilityLabel(),
          ],
        ),
      );
    }
    // A scrollable TabBar shrinks to its labels (and the page's column would centre it), so the
    // hairline is drawn full width here and the underline paints over its last point.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ConversationDetailInk.hairline)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                // The 44 pt tabs hold their labels up to this scale; past it the labels stop
                // growing instead of clipping, as the system's own tab bars do.
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.6,
                  child: TabBar(
                    controller: controller,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    padding: EdgeInsets.zero,
                    labelPadding: const EdgeInsetsDirectional.only(end: 22),
                    indicatorSize: TabBarIndicatorSize.label,
                    indicator: UnderlineTabIndicator(borderSide: BorderSide(color: OmiColors.textPrimary, width: 2)),
                    dividerHeight: 0,
                    labelColor: OmiColors.textPrimary,
                    unselectedLabelColor: ConversationDetailInk.label,
                    labelStyle: style,
                    unselectedLabelStyle: style,
                    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                    splashFactory: NoSplash.splashFactory,
                    onTap: (index) {
                      OmiHaptics.selection();
                      onTap(index);
                    },
                    tabs: [
                      Tab(key: const Key('conversation_tab_summary'), height: 44, text: l10n.summary),
                      Tab(key: const Key('conversation_tab_transcript'), height: 44, text: l10n.transcript),
                    ],
                  ),
                ),
              ),
            ),
            if (showVisibility) const _VisibilityLabel(),
          ],
        ),
      ),
    );
  }
}

/// "Shared" with a globe in green, only when the conversation is not private (the default).
class _VisibilityLabel extends StatelessWidget {
  const _VisibilityLabel();

  @override
  Widget build(BuildContext context) {
    final conversation = context.watch<ConversationDetailProvider>().conversationOrNull;
    if (conversation == null || conversation.visibility == ConversationVisibility.private_) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final label = l10n.shared;
    final ink = OmiColors.success;
    return Semantics(
      button: true,
      label: '${l10n.visibility}: $label',
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('conversation_visibility'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          OmiHaptics.selection();
          trackConversationAction(ConversationActionAction.visibility, ConversationActionSurface.detailBody);
          ConversationVisibilitySheet.show(context, conversation);
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: OmiSpacing.xs),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FaIcon(FontAwesomeIcons.globe, size: 12, color: ink),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: OmiType.footnote.copyWith(color: ink, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

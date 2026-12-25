import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/action_items.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/schema/action_item.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/episodes/episode_moments_section.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/backend/http/api/users.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/conversation_summary_selection.dart';
import 'package:omi/pages/conversation_detail/widgets.dart';
import 'package:omi/pages/conversation_detail/widgets/summarized_apps_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_generation.dart';
import 'package:omi/pages/on_device/on_device_provenance_section.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/services/app_review_service.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/utils/analytics/product_telemetry.dart';
import 'package:omi/utils/analytics/analytics_manager.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/widgets/app_review_prompt.dart';
import 'package:omi/ui/ui.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:uuid/uuid.dart';

import 'conversation_markdown_widget.dart';
import 'conversation_screenshots_section.dart';
import 'conversation_section_sources.dart';
import 'recording_scene.dart';
import 'recording_task.dart';
import 'feedback_prompt_policy.dart';
import 'feedback_sheet.dart';
import 'summary_mind_map_card.dart';
import 'summary_task_recovery.dart';
import 'summary_template_catalog.dart';

class SummaryTab extends StatefulWidget {
  final bool reviewEnabled;
  final ValueChanged<bool>? onEditingChanged;
  final ValueChanged<String>? onOpenSource;
  final String searchQuery;
  final int currentResultIndex;
  final VoidCallback? onTapWhenSearchEmpty;

  /// Switches the page to the Transcript tab.
  final VoidCallback? onOpenTranscript;

  /// Opens Share Card Studio for the currently displayed summary.
  final VoidCallback? onOpenShareCard;
  final bool tasksOnly;
  final bool active;
  final int initialSection;
  final WidgetBuilder? headerBuilder;
  final List<ServerConversation> es100Chapters;

  const SummaryTab(
      {super.key,
      this.reviewEnabled = false,
      this.onEditingChanged,
      this.onOpenSource,
      this.searchQuery = '',
      this.currentResultIndex = -1,
      this.onTapWhenSearchEmpty,
      this.onOpenTranscript,
      this.onOpenShareCard,
      this.tasksOnly = false,
      this.active = true,
      this.initialSection = 0,
      this.headerBuilder,
      this.es100Chapters = const []});

  @override
  State<SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<SummaryTab> with AutomaticKeepAliveClientMixin {
  bool _isEditing = false;
  late int _section = widget.tasksOnly ? 1 : widget.initialSection;
  final _pendingTasks = <int>{};
  final _pendingSavedTasks = <String>{};
  String? _taskConversationId;
  Future<List<ActionItemWithMetadata>?>? _savedTasks;
  int? _expandedOutlineIndex;
  String? _expandedTaskSourceKey;

  @override
  void didUpdateWidget(covariant SummaryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tasksOnly && widget.active && !oldWidget.active) {
      final id = context.read<ConversationDetailProvider>().conversationOrNull?.id;
      if (id != null && _taskConversationId == id) _savedTasks = _loadSavedTasks(id);
    }
  }

  Future<List<ActionItemWithMetadata>?> _loadSavedTasks(String conversationId) async {
    try {
      final items = <ActionItemWithMetadata>[];
      while (true) {
        final page = await tryGetActionItems(conversationId: conversationId, offset: items.length);
        if (page == null) return null;
        items.addAll(page.actionItems);
        if (!page.hasMore) return items;
        if (page.actionItems.isEmpty) return null;
      }
    } catch (_) {
      return null;
    }
  }

  void _refreshSavedTasks(String conversationId) {
    if (!mounted || context.read<ConversationDetailProvider>().conversationOrNull?.id != conversationId) return;
    setState(() => _savedTasks = _loadSavedTasks(conversationId));
  }

  Future<void> _setSavedItemState(String conversationId, String id, bool value) async {
    if (!_pendingSavedTasks.add(id)) return;
    final tasks = context.read<ActionItemsProvider?>();
    setState(() {});
    try {
      final saved = await updateActionItem(id, completed: value);
      if (!mounted) return;
      if (saved == null) {
        OmiFeedback.error(context, context.l10n.failedTryAgain);
        return;
      }
      unawaited(tasks?.receiveSavedTask(id));
      _refreshSavedTasks(conversationId);
    } catch (_) {
      if (mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
    } finally {
      _pendingSavedTasks.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _setItemState(
      ConversationDetailProvider provider, ServerConversation conversation, int index, bool value) async {
    if (!_pendingTasks.add(index)) return;
    setState(() {});
    final item = conversation.structured.actionItems[index];
    try {
      final saved = await setConversationActionItemState(conversation.id, [item.sourceIndex ?? index], [value]);
      if (!mounted || provider.conversationOrNull?.id != conversation.id) return;
      if (saved &&
          index < provider.conversation.structured.actionItems.length &&
          provider.conversation.structured.actionItems[index].description == item.description) {
        provider.updateActionItemState(value, index);
      } else if (!saved) {
        OmiFeedback.error(context, context.l10n.failedTryAgain);
      }
    } catch (_) {
      if (mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
    } finally {
      _pendingTasks.remove(index);
      if (mounted) setState(() {});
    }
  }

  Widget _summarySections(BuildContext context, ServerConversation conversation, ConversationDetailProvider provider) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final notes = conversation.structured;
    final sections = notes.sections.where((section) => section.heading.trim().isNotEmpty).toList();
    final visibleActions = notes.actionItems.where((item) => !item.deleted).toList();
    final availableSources = ConversationSummarySelection.available(conversation);
    final selectedSource = provider.getDisplayedSummarySelection();
    final appSources = [for (final source in availableSources) if (source.isApp) source];
    final omiSource = availableSources.where((source) => !source.isApp).firstOrNull;
    if (_section == 1 && _taskConversationId != conversation.id) {
      _taskConversationId = conversation.id;
      _savedTasks = _loadSavedTasks(conversation.id);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.tasksOnly)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 14),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, (index, label)) in [
                    (0, zh ? '核心纪要' : 'Minutes'),
                    (2, zh ? '内容大纲' : 'Outline'),
                    (
                      1,
                      zh
                          ? (visibleActions.isNotEmpty ? '行动项 ${visibleActions.length}' : '行动项')
                          : (visibleActions.isNotEmpty ? 'Tasks ${visibleActions.length}' : 'Tasks'),
                    ),
                  ].indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Semantics(
                      selected: !selectedSource.isApp && _section == index,
                      button: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (selectedSource.isApp && omiSource != null) {
                            provider.showSummarySource(omiSource);
                          }
                          setState(() {
                            _section = index;
                            if (index == 1) {
                              _taskConversationId = conversation.id;
                              _savedTasks = _loadSavedTasks(conversation.id);
                            }
                          });
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 34),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                          decoration: BoxDecoration(
                            color: !selectedSource.isApp && _section == index
                                ? HmColors.segmentedThumb
                                : HmColors.chipBg,
                            borderRadius: OmiRadius.pillAll,
                            boxShadow: !selectedSource.isApp && _section == index ? HmColors.cardShadowForTheme : null,
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: !selectedSource.isApp && _section == index ? FontWeight.w600 : FontWeight.w500,
                              color:
                                  !selectedSource.isApp && _section == index ? HmColors.text : HmColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  for (final source in appSources) ...[
                    const SizedBox(width: 8),
                    Semantics(
                      selected: selectedSource.sourceKey == source.sourceKey,
                      button: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          provider.showSummarySource(source);
                          if (_section != 0) setState(() => _section = 0);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 34),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                          decoration: BoxDecoration(
                            color: selectedSource.sourceKey == source.sourceKey
                                ? HmColors.segmentedThumb
                                : HmColors.chipBg,
                            borderRadius: OmiRadius.pillAll,
                            boxShadow: selectedSource.sourceKey == source.sourceKey
                                ? HmColors.cardShadowForTheme
                                : null,
                          ),
                          child: Text(
                            summarySourceName(provider, source.appId, context.l10n),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: selectedSource.sourceKey == source.sourceKey
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: selectedSource.sourceKey == source.sourceKey
                                  ? HmColors.text
                                  : HmColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Semantics(
                    button: true,
                    label: zh ? '添加或切换 AI 总结模版' : 'Add summary template',
                    child: GestureDetector(
                      key: const Key('summary_add_template_button'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => showSummarizedAppsSheet(context, es100Chapters: widget.es100Chapters),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 34, minWidth: 34),
                        alignment: Alignment.center,
                        padding: EdgeInsets.symmetric(horizontal: appSources.isEmpty ? 12 : 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: HmColors.chipBg,
                          borderRadius: OmiRadius.pillAll,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_rounded, size: 15, color: HmColors.text),
                            if (appSources.isEmpty) ...[
                              const SizedBox(width: 3),
                              Text(
                                zh ? '添加模版' : 'Templates',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: HmColors.text,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_section == 1)
          HmCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.l10n.tasks, style: HmType.section),
            for (final (index, item) in notes.actionItems.indexed)
              if (!item.deleted) ...[
                Builder(
                  builder: (context) {
                    final disabled = _pendingTasks.contains(index);
                    final taskKey = 'task:$index';
                    final hasAudioSources = conversation.hasAudio() && widget.onOpenSource != null;
                    final sourceIDs = <String>[
                      ...item.sourceSegmentIds,
                      for (final claim in notes.noteClaims)
                        if (claim.target == '/action_items/${item.sourceIndex ?? index}/description' &&
                            item.description.contains(claim.text))
                          for (final evidence in claim.evidenceSources ?? const [])
                            if (evidence.sourceKind == 'speech' && evidence.sourceRef != null) evidence.sourceRef!,
                    ];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: IgnorePointer(
                                ignoring: disabled,
                                child: Opacity(
                                  opacity: disabled ? 0.5 : 1,
                                  child: DefaultTextStyle.merge(
                                    style: HmType.body,
                                    child: OmiCheckboxRow(
                                      label: item.description,
                                      value: item.completed,
                                      onChanged: (value) {
                                        if (!disabled) _setItemState(provider, conversation, index, value);
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (hasAudioSources && sourceIDs.isNotEmpty)
                              OmiIconButton(
                                icon: Icon(
                                  Icons.graphic_eq_rounded,
                                  size: 16,
                                  color: _expandedTaskSourceKey == taskKey
                                      ? HmColors.accent
                                      : HmColors.textTertiary,
                                ),
                                label: zh ? '听原声' : 'Play original',
                                onPressed: () => setState(() =>
                                    _expandedTaskSourceKey = _expandedTaskSourceKey == taskKey ? null : taskKey),
                              ),
                          ],
                        ),
                        if (hasAudioSources && _expandedTaskSourceKey == taskKey)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConversationSectionSourcesButton(
                              heading: item.description,
                              sourceIDs: sourceIDs,
                              transcriptSegments: conversation.transcriptSegments,
                              onOpenSource: widget.onOpenSource!,
                              textButton: true,
                              showTime: true,
                              recordingStart: conversation.startedAt,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            FutureBuilder<List<ActionItemWithMetadata>?>(
              key: ValueKey(conversation.id),
              future: _savedTasks,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                      child: OmiSpinner(size: OmiSpinnerSize.small),
                    ),
                  );
                }
                final saved = snapshot.data;
                if (saved == null) {
                  return TextButton(
                    onPressed: () => _refreshSavedTasks(conversation.id),
                    child: Text(context.l10n.couldNotLoadTasksTryAgain),
                  );
                }
                final embeddedDescriptions = visibleActions.map((item) => item.description.trim()).toSet();
                final extra = saved.where((item) => !embeddedDescriptions.contains(item.description.trim()));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in extra) ...[
                      Builder(
                        builder: (context) {
                          final disabled = item.isLocked || _pendingSavedTasks.contains(item.id);
                          final taskKey = 'saved:${item.id}';
                          final sourceIDs = <String>[
                            for (final source in item.provenance ?? const [])
                              if (source.id == conversation.id) ...?source.transcriptSegmentIds,
                          ];
                          final hasAudioSources = conversation.hasAudio() && widget.onOpenSource != null;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: IgnorePointer(
                                      ignoring: disabled,
                                      child: Opacity(
                                        opacity: disabled ? 0.5 : 1,
                                        child: DefaultTextStyle.merge(
                                          style: HmType.body,
                                          child: OmiCheckboxRow(
                                            label: item.description,
                                            value: item.completed,
                                            onChanged: (value) {
                                              if (!disabled) _setSavedItemState(conversation.id, item.id, value);
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (hasAudioSources && sourceIDs.isNotEmpty)
                                    OmiIconButton(
                                      icon: Icon(
                                        Icons.graphic_eq_rounded,
                                        size: 16,
                                        color: _expandedTaskSourceKey == taskKey
                                            ? HmColors.accent
                                            : HmColors.textTertiary,
                                      ),
                                      label: zh ? '听原声' : 'Play original',
                                      onPressed: () => setState(() =>
                                          _expandedTaskSourceKey = _expandedTaskSourceKey == taskKey ? null : taskKey),
                                    ),
                                ],
                              ),
                              if (hasAudioSources && _expandedTaskSourceKey == taskKey)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: ConversationSectionSourcesButton(
                                    heading: item.description,
                                    sourceIDs: sourceIDs,
                                    transcriptSegments: conversation.transcriptSegments,
                                    onOpenSource: widget.onOpenSource!,
                                    textButton: true,
                                    showTime: true,
                                    recordingStart: conversation.startedAt,
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                    if (visibleActions.isEmpty && extra.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: OmiSpacing.xs),
                        child: Text(
                          context.l10n.tasksFromSummaryHint,
                          style: HmType.caption,
                        ),
                      ),
                  ],
                );
              },
            ),
            if (!conversation.isLocked && !conversation.id.startsWith('ondevice-'))
              Wrap(
                children: [
                  TextButton(
                    onPressed: () => addRecordingTask(
                      context,
                      conversationId: conversation.id,
                      lines: const [],
                      initialDescription: '',
                      onSaved: () => _refreshSavedTasks(conversation.id),
                    ),
                    child: Text(context.l10n.addTask),
                  ),
                  if (conversation.transcriptSegments.isNotEmpty)
                    TextButton(
                      onPressed: provider.loadingReprocessConversation
                          ? null
                          : () async {
                              if (await provider.reprocessConversation(forceOmi: true)) {
                                _refreshSavedTasks(conversation.id);
                              }
                            },
                      child: Text(context.l10n.extractTasksAgain),
                    ),
                ],
              ),
          ])),
        if (_section == 2)
          HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(zh ? '内容大纲' : 'Outline', style: HmType.section),
                const SizedBox(height: OmiSpacing.sm),
                for (final (index, section) in sections.indexed) ...[
                  if (index > 0) Divider(color: HmColors.divider, height: OmiSpacing.lg),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: conversation.hasAudio() &&
                            widget.onOpenSource != null &&
                            (section.sourceSegmentIds?.isNotEmpty ?? false)
                        ? () => setState(() => _expandedOutlineIndex = _expandedOutlineIndex == index ? null : index)
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(section.heading, style: HmType.cardTitle),
                        if (section.bodyMarkdown.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: OmiSpacing.xs),
                            child: MarkdownBody(
                              data: normalizeMarkdownForCjk(section.bodyMarkdown),
                              styleSheet: MarkdownStyleSheet(p: HmType.secondary.copyWith(height: 1.45)),
                            ),
                          ),
                        if (_expandedOutlineIndex == index &&
                            conversation.hasAudio() &&
                            widget.onOpenSource != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConversationSectionSourcesButton(
                              heading: section.heading,
                              sourceIDs: section.sourceSegmentIds ?? const [],
                              transcriptSegments: conversation.transcriptSegments,
                              onOpenSource: widget.onOpenSource!,
                              textButton: true,
                              showTime: true,
                              recordingStart: conversation.startedAt,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (sections.isEmpty) Text(zh ? '这条记录暂无内容大纲' : 'No outline for this recording', style: HmType.caption),
              ],
            ),
          ),
      ],
    );
  }

  @override
  bool get wantKeepAlive => true;

  /// A moment recorded in another conversation of the same episode opens that conversation.
  Future<void> _openConversation(BuildContext context, String id) async {
    final known = context.read<ConversationProvider?>()?.conversations.where((c) => c.id == id).firstOrNull;
    final conversation = known ?? await getConversationById(id);
    if (conversation == null || !context.mounted) return;
    final chapters = widget.es100Chapters.any((c) => c.id == id) ? widget.es100Chapters : const <ServerConversation>[];
    routeToPage(context, ConversationDetailPage(conversation: conversation, es100Chapters: chapters));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.tasksOnly) {
      return Consumer<ConversationDetailProvider>(
        builder: (context, provider, _) {
          final conversation = provider.conversationOrNull;
          if (conversation == null) return const Center(child: OmiSpinner());
          if (conversation.isLocked) {
            return Center(child: Text(context.l10n.upgradeToUnlimited, style: HmType.secondary));
          }
          if (conversation.status != ConversationStatus.completed && !conversation.discarded) {
            return Center(child: Text(context.l10n.processing, style: HmType.secondary));
          }
          if (conversation.discarded) {
            return Center(child: Text(context.l10n.tasksFromSummaryHint, style: HmType.secondary));
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.md, OmiSpacing.md, 150),
            child: _summarySections(context, conversation, provider),
          );
        },
      );
    }
    return GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.translucent,
      onTap: () {
        FocusScope.of(context).unfocus();
        // If search is empty, call the callback to close search
        if (widget.searchQuery.isEmpty && widget.onTapWhenSearchEmpty != null) {
          widget.onTapWhenSearchEmpty!();
        }
      },
      child: Consumer<ConversationDetailProvider>(
        builder: (context, provider, child) {
          final conversation = provider.conversationOrNull;
          final discarded = conversation?.discarded ?? true;
          // Base the surrounding tab state on the summary the user is actually looking at
          // (the displayed source chip), not the canonical server selection.
          final summarySelection = provider.getDisplayedSummarySelection();
          final ios = defaultTargetPlatform == TargetPlatform.iOS;
          final showSections = ios &&
              conversation != null &&
              !discarded &&
              !conversation.isLocked &&
              conversation.status == ConversationStatus.completed &&
              !_isEditing &&
              widget.searchQuery.isEmpty &&
              !provider.isReprocessingOpenConversation;
          final showMinutes = !showSections || summarySelection.isApp || _section == 0;
          // Room under the tab row (Omi v8 `.sum`). A leading section heading brings its own.
          final leadsWithHeading = summarySelection.content.trimLeft().startsWith('#');
          // App-result summaries require result coordinates for trustworthy
          // feedback provenance. Keep this prompt on the canonical overview /
          // sections population until that wire is available.
          final hasSummaryFeedback =
              !discarded && !summarySelection.isApp && summarySelection.content.trim().isNotEmpty;
          final hasRecordingFeedback = !discarded &&
              conversation != null &&
              conversation.status == ConversationStatus.completed &&
              conversation.audioFiles.isNotEmpty;
          final feedbackKind = conversation == null
              ? null
              : feedbackPromptKindForTarget(
                  targetId: conversation.id,
                  hasSummary: hasSummaryFeedback,
                  hasRecording: hasRecordingFeedback,
                );
          return AppReviewPrompt(
            contentId: conversation?.id ?? '',
            moment: AppReviewMoment.conversationRead,
            enabled: widget.reviewEnabled &&
                !_isEditing &&
                !provider.isLoading &&
                !provider.loadingReprocessConversation &&
                conversation?.status == ConversationStatus.completed &&
                !discarded &&
                summarySelection.content.trim().isNotEmpty,
            child: Stack(
              children: [
                CustomScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
                  // The page leaves the side margin to each tab; everything here sits inside it
                  // except the screenshot strip, which scrolls edge to edge.
                  slivers: [
                    if (widget.headerBuilder case final buildHeader?)
                      SliverToBoxAdapter(child: buildHeader(context)),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                      sliver: SliverMainAxisGroup(slivers: [
                        // Room under header/title before summary sections or editor prose.
                        SliverToBoxAdapter(
                            child: SizedBox(height: widget.headerBuilder != null ? 4 : (leadsWithHeading ? 0 : 18))),
                        // Where the transcript and summary were made, when the phone made them.
                        // Redo with Omi Cloud waits on a re-transcription endpoint.
                        if (conversation != null && !discarded)
                          SliverToBoxAdapter(child: OnDeviceProvenanceSection(conversationId: conversation.id)),
                        if (showSections) SliverToBoxAdapter(child: _summarySections(context, conversation, provider)),
                        if (discarded)
                          const SliverToBoxAdapter(child: ReprocessDiscardedWidget())
                        else if (showMinutes)
                          GetAppsWidgets(
                            key: ValueKey(('summary-editor', conversation?.id)),
                            onOpenSource: widget.onOpenSource,
                            searchQuery: widget.searchQuery,
                            currentResultIndex: widget.currentResultIndex,
                            onOpenTranscript: widget.onOpenTranscript,
                            canStartEditing: () {
                              final connectivityProvider = Provider.of<ConnectivityProvider>(context, listen: false);
                              if (!connectivityProvider.isConnected) {
                                ConnectivityProvider.showNoInternetDialog(context);
                                return false;
                              }
                              return true;
                            },
                            onEditStarted: (_) {
                              setState(() => _isEditing = true);
                              widget.onEditingChanged?.call(true);
                              PlatformManager.instance.analytics.editSummaryStarted();
                            },
                            onEditFinished: () {
                              if (!mounted) return;
                              setState(() => _isEditing = false);
                              widget.onEditingChanged?.call(false);
                            },
                            onEditCancelled: (_) => PlatformManager.instance.analytics.editSummaryCancelled(),
                            onSaveSummarySelection: (selection, newContent) {
                              PlatformManager.instance.analytics.editSummarySaved();
                              context.read<ConversationDetailProvider>().saveEditingSummarySelection(
                                    selection,
                                    newContent,
                                  );
                            },
                          ),
                        if (conversation != null &&
                            !_isEditing &&
                            !summarySelection.isApp &&
                            !provider.isLoading &&
                            !provider.loadingReprocessConversation)
                          SliverToBoxAdapter(child: SummaryTaskRecovery(conversation: conversation)),
                        if (conversation != null &&
                            !_isEditing &&
                            showMinutes &&
                            !discarded &&
                            !conversation.isLocked &&
                            !provider.loadingReprocessConversation &&
                            widget.onOpenShareCard != null &&
                            isSocialShareTemplateId(summarySelection.appId) &&
                            summarySelection.content.trim().isNotEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: Material(
                                color: const Color(0xFFEA580C).withValues(alpha: HmColors.isDark ? 0.18 : 0.09),
                                borderRadius: BorderRadius.circular(14),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: widget.onOpenShareCard,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFEA580C).withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: const Icon(
                                            Icons.card_giftcard_rounded,
                                            size: 18,
                                            color: Color(0xFFEA580C),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                Localizations.localeOf(context).languageCode == 'zh'
                                                    ? '生成高清分享卡'
                                                    : 'Create share card',
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: HmColors.text,
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                Localizations.localeOf(context).languageCode == 'zh'
                                                    ? '多款杂志皮肤 · 一键发给 TA 或朋友圈'
                                                    : 'Editorial themes · Ready to share',
                                                style: TextStyle(fontSize: 11.5, color: HmColors.textSecondary),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          size: 14,
                                          color: Color(0xFFEA580C),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (conversation != null &&
                            !_isEditing &&
                            showMinutes &&
                            !discarded &&
                            !conversation.isLocked &&
                            !provider.loadingReprocessConversation &&
                            summarySelection.content.trim().isNotEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 18, bottom: 4),
                              child: SummaryMindMapCard(
                                title: conversation.structured.title,
                                markdown: summarySelection.content,
                              ),
                            ),
                          ),
                      ]),
                    ),
                    // Where the Mac puts its strip: after the note's own sections. Only a completed
                    // conversation can have adjudicated screenshots.
                    if (!discarded && conversation != null && conversation.status == ConversationStatus.completed)
                      ConversationScreenshotsSection(
                        key: ValueKey('conversation-screenshots-${conversation.id}'),
                        conversationId: conversation.id,
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                      sliver: SliverMainAxisGroup(slivers: [
                        // The episode this conversation belonged to, when it had several moments.
                        if (!ios && !discarded && conversation != null && conversation.status == ConversationStatus.completed)
                          SliverToBoxAdapter(
                            child: EpisodeMomentsSection(
                              key: ValueKey('episode-moments-${conversation.id}'),
                              conversationId: conversation.id,
                              onOpenConversation: (id) => _openConversation(context, id),
                            ),
                          ),
                        if (feedbackKind == FeedbackPromptKind.summary)
                          SummaryFeedbackPrompt(
                            key: ValueKey('summary-feedback-${conversation?.id ?? ''}'),
                            conversationId: conversation?.id,
                          ),
                        if (feedbackKind == FeedbackPromptKind.recording && conversation != null)
                          RecordingQualityFeedbackPrompt(
                            key: ValueKey('recording-feedback-${conversation.id}'),
                            recordingId: conversation.id,
                          ),
                        if (conversation != null && !conversation.isLocked && ios)
                          SliverToBoxAdapter(
                              child: RecordingScene(key: ValueKey(conversation.id), conversation: conversation))
                        else
                          const SliverToBoxAdapter(child: GetGeolocationWidgets()),
                        const SliverToBoxAdapter(child: SizedBox(height: 150)),
                      ]),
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

/// A sparse, object-level usefulness prompt for generated summaries. The
/// attempt starts when the prompt is actually eligible/visible and only
/// completes successfully after the server accepts the rating.
class SummaryFeedbackPrompt extends StatefulWidget {
  final String? conversationId;

  /// Test seam for the [submitMobileFeedback] request path; production leaves
  /// this null and submits through the real ledger API.
  final MobileFeedbackSubmit? submitFeedback;

  const SummaryFeedbackPrompt({super.key, required this.conversationId, this.submitFeedback});

  @override
  State<SummaryFeedbackPrompt> createState() => _SummaryFeedbackPromptState();
}

/// A separate recording-quality prompt keeps audio/transcription problems
/// distinct from usefulness of the generated summary. The recording target is
/// the conversation's server-owned recording-session key.
class RecordingQualityFeedbackPrompt extends StatefulWidget {
  final String? recordingId;

  /// Test seam for the [submitMobileFeedback] request path; production leaves
  /// this null and submits through the real ledger API.
  final MobileFeedbackSubmit? submitFeedback;

  const RecordingQualityFeedbackPrompt({super.key, required this.recordingId, this.submitFeedback});

  @override
  State<RecordingQualityFeedbackPrompt> createState() => _RecordingQualityFeedbackPromptState();
}

class _RecordingQualityFeedbackPromptState extends State<RecordingQualityFeedbackPrompt> {
  ProductAttempt? _attempt;
  bool _dismissed = false;
  bool _responded = false;
  bool _saving = false;
  bool _visible = false;
  bool? _eligible;
  bool _policyClaimed = false;
  Future<void>? _claimFuture;
  String? _feedbackId;
  int? _pendingValue;
  MobileFeedbackReason? _pendingReason;

  @override
  void initState() {
    super.initState();
    _loadEligibility();
  }

  Future<void> _loadEligibility() async {
    final id = widget.recordingId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    final eligible = await FeedbackPromptPolicy.instance.canShow(id);
    if (!mounted || id != widget.recordingId || identityEpoch != AnalyticsManager.identityEpoch) return;
    setState(() => _eligible = eligible);
  }

  Future<void> _claimIfVisible() {
    if (!_visible || _policyClaimed || _eligible != true) return Future<void>.value();
    final pending = _claimFuture;
    if (pending != null) return pending;
    final id = widget.recordingId;
    if (id == null || id.isEmpty) return Future<void>.value();
    final identityEpoch = AnalyticsManager.identityEpoch;
    late final Future<void> tracked;
    tracked = _performClaim(id, identityEpoch).whenComplete(() {
      if (identical(_claimFuture, tracked)) _claimFuture = null;
    });
    _claimFuture = tracked;
    return tracked;
  }

  Future<void> _performClaim(String id, int identityEpoch) async {
    bool claimed;
    try {
      claimed = await FeedbackPromptPolicy.instance.claim(id);
    } catch (_) {
      claimed = false;
    }
    if (!mounted || id != widget.recordingId || identityEpoch != AnalyticsManager.identityEpoch) return;
    if (!claimed) {
      setState(() => _eligible = false);
      return;
    }
    setState(() => _policyClaimed = true);
    _ensureExposed();
  }

  void _ensureExposed() {
    if (_attempt != null || _dismissed || _responded || !_visible || !_policyClaimed) return;
    final id = widget.recordingId;
    if (id == null || id.isEmpty) return;
    _attempt = ProductTelemetry.instance.start(
      ProductJourney.recordingFeedback,
      surface: ProductSurface.conversationDetail,
      objectId: RecordReference.fromId(id),
    );
  }

  Future<void> _submit(int value, {MobileFeedbackReason? reason}) async {
    if (_saving || _responded) return;
    final id = widget.recordingId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    await _claimIfVisible();
    if (!mounted || id != widget.recordingId || identityEpoch != AnalyticsManager.identityEpoch) return;
    _ensureExposed();
    if (_attempt == null) return;
    if (_pendingValue != value || _pendingReason != reason) {
      _feedbackId = const Uuid().v4();
      _pendingValue = value;
      _pendingReason = reason;
    }
    final feedbackId = _feedbackId;
    final attempt = _attempt;
    setState(() => _saving = true);
    MobileFeedbackReceipt? receipt;
    try {
      receipt = await (widget.submitFeedback ?? submitMobileFeedback)(
        kind: MobileFeedbackKind.recordingQuality,
        targetKind: MobileFeedbackTargetKind.conversation,
        targetId: id,
        value: value,
        reason: reason,
        feedbackId: feedbackId,
        correlationId: _attempt?.correlationId,
      );
    } catch (_) {
      receipt = null;
    }
    if (!mounted) return;
    if (identityEpoch != AnalyticsManager.identityEpoch || !identical(attempt, _attempt)) {
      attempt?.complete(ProductOutcome.superseded);
      if (identical(attempt, _attempt)) {
        setState(() => _saving = false);
        _attempt = null;
      }
      return;
    }
    if (receipt == null) {
      _attempt?.complete(ProductOutcome.failure, failure: ProductFailure.unknown);
      _attempt = null;
      setState(() => _saving = false);
      return;
    }
    _attempt?.complete(ProductOutcome.success);
    unawaited(FeedbackPromptPolicy.instance.recordDecision(id));
    setState(() {
      _responded = true;
      _saving = false;
    });
  }

  Future<void> _dismiss() async {
    if (_responded || _dismissed || _saving) return;
    final id = widget.recordingId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    await _claimIfVisible();
    if (!mounted || id != widget.recordingId || identityEpoch != AnalyticsManager.identityEpoch) return;
    _ensureExposed();
    _attempt?.complete(ProductOutcome.cancelled);
    unawaited(FeedbackPromptPolicy.instance.recordDecision(id));
    setState(() => _dismissed = true);
  }

  /// Opens the quick feedback sheet. Picking an option there submits through
  /// [_submit]; closing the sheet without a choice leaves the prompt as-is.
  Future<void> _openFeedbackSheet() async {
    if (_saving || !_policyClaimed) return;
    await showFeedbackReasonSheet(
      context,
      title: context.l10n.feedbackTitleAudioQuality,
      population: FeedbackReasonPopulation.recording,
      onSubmit: (value, reason) => _submit(value, reason: reason),
    );
  }

  @override
  void dispose() {
    if (!_responded && !_dismissed && _attempt != null) {
      _attempt!.complete(ProductOutcome.unobserved);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.recordingId == null || widget.recordingId!.isEmpty || _dismissed || _responded || _eligible != true) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return SliverToBoxAdapter(
      child: VisibilityDetector(
        key: ValueKey('recording-feedback-visibility-${widget.recordingId}'),
        onVisibilityChanged: (info) {
          final visible = info.visibleFraction > 0;
          if (visible == _visible || !mounted) return;
          setState(() => _visible = visible);
          if (visible) unawaited(_claimIfVisible());
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.lgAll),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.feedbackTitleAudioQuality,
                        style: OmiType.footnote.copyWith(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.feedbackSubtitleAudioQuality,
                        style: OmiType.caption.copyWith(color: OmiColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                OmiButton.secondary(
                  key: const ValueKey('recording_feedback_give_feedback'),
                  label: context.l10n.feedbackGiveFeedback,
                  size: OmiButtonSize.compact,
                  // The sheet is a chooser, not work: don't hand its future to
                  // OmiButton or the button would spin for as long as it's open.
                  onPressed: _saving || !_policyClaimed ? null : () => unawaited(_openFeedbackSheet()),
                ),
                IconButton(
                  tooltip: context.l10n.close,
                  onPressed: _saving || !_policyClaimed ? null : _dismiss,
                  icon: const Icon(Icons.close, size: 18),
                  color: OmiColors.textPrimary.withValues(alpha: 0.54),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryFeedbackPromptState extends State<SummaryFeedbackPrompt> {
  ProductAttempt? _attempt;
  bool _dismissed = false;
  bool _responded = false;
  bool _saving = false;
  bool? _eligible;
  bool _visible = false;
  bool _policyClaimed = false;
  Future<void>? _claimFuture;
  String? _feedbackId;
  int? _pendingValue;
  MobileFeedbackReason? _pendingReason;

  @override
  void initState() {
    super.initState();
    _loadEligibility();
  }

  @override
  void didUpdateWidget(covariant SummaryFeedbackPrompt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversationId != widget.conversationId) {
      _attempt?.complete(ProductOutcome.superseded);
      _attempt = null;
      _dismissed = false;
      _responded = false;
      _saving = false;
      _eligible = null;
      _visible = false;
      _policyClaimed = false;
      _claimFuture = null;
      _feedbackId = null;
      _pendingValue = null;
      _pendingReason = null;
      _loadEligibility();
    }
  }

  Future<void> _loadEligibility() async {
    final id = widget.conversationId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    final eligible = await FeedbackPromptPolicy.instance.canShow(id);
    if (!mounted || id != widget.conversationId || identityEpoch != AnalyticsManager.identityEpoch) return;
    setState(() => _eligible = eligible);
  }

  Future<void> _claimIfVisible() {
    if (!_visible || _policyClaimed || _eligible != true) return Future<void>.value();
    final pending = _claimFuture;
    if (pending != null) return pending;
    final id = widget.conversationId;
    if (id == null || id.isEmpty) return Future<void>.value();
    final identityEpoch = AnalyticsManager.identityEpoch;
    late final Future<void> tracked;
    tracked = _performClaim(id, identityEpoch).whenComplete(() {
      if (identical(_claimFuture, tracked)) _claimFuture = null;
    });
    _claimFuture = tracked;
    return tracked;
  }

  Future<void> _performClaim(String id, int identityEpoch) async {
    bool claimed;
    try {
      claimed = await FeedbackPromptPolicy.instance.claim(id);
    } catch (_) {
      claimed = false;
    }
    if (!mounted || id != widget.conversationId || identityEpoch != AnalyticsManager.identityEpoch) return;
    if (!claimed) {
      setState(() => _eligible = false);
      return;
    }
    setState(() => _policyClaimed = true);
    _ensureExposed();
  }

  void _ensureExposed() {
    if (_attempt != null || _dismissed || _responded || _eligible != true || !_visible || !_policyClaimed) return;
    final id = widget.conversationId;
    if (id == null || id.isEmpty) return;
    _attempt = ProductTelemetry.instance.start(
      ProductJourney.summaryFeedback,
      surface: ProductSurface.conversationDetail,
      objectId: RecordReference.fromId(id),
    );
  }

  Future<void> _submit(int value, {MobileFeedbackReason? reason}) async {
    if (_saving || _responded) return;
    final id = widget.conversationId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    await _claimIfVisible();
    if (!mounted || id != widget.conversationId || identityEpoch != AnalyticsManager.identityEpoch) return;
    _ensureExposed();
    if (_attempt == null) return;
    if (_pendingValue != value || _pendingReason != reason) {
      _feedbackId = const Uuid().v4();
      _pendingValue = value;
      _pendingReason = reason;
    }
    final feedbackId = _feedbackId;
    final attempt = _attempt;
    setState(() => _saving = true);
    MobileFeedbackReceipt? receipt;
    try {
      receipt = await (widget.submitFeedback ?? submitMobileFeedback)(
        kind: MobileFeedbackKind.summaryHelpfulness,
        targetKind: MobileFeedbackTargetKind.conversation,
        targetId: id,
        value: value,
        reason: reason,
        feedbackId: feedbackId,
        correlationId: _attempt?.correlationId,
      );
    } catch (_) {
      receipt = null;
    }
    if (!mounted) return;
    if (identityEpoch != AnalyticsManager.identityEpoch || !identical(attempt, _attempt)) {
      attempt?.complete(ProductOutcome.superseded);
      if (identical(attempt, _attempt)) {
        setState(() => _saving = false);
        _attempt = null;
      }
      return;
    }
    if (receipt == null) {
      _attempt?.complete(ProductOutcome.failure, failure: ProductFailure.unknown);
      _attempt = null;
      setState(() => _saving = false);
      return;
    }
    _attempt?.complete(ProductOutcome.success);
    unawaited(FeedbackPromptPolicy.instance.recordDecision(id));
    if (value > 0) {
      ProductTelemetry.instance.value(
        ProductValue.feedbackHelpful,
        surface: ProductSurface.conversationDetail,
        objectId: RecordReference.fromId(id),
      );
    }
    setState(() {
      _responded = true;
      _saving = false;
    });
  }

  Future<void> _dismiss() async {
    if (_responded || _dismissed) return;
    final id = widget.conversationId;
    if (id == null || id.isEmpty) return;
    final identityEpoch = AnalyticsManager.identityEpoch;
    await _claimIfVisible();
    if (!mounted || id != widget.conversationId || identityEpoch != AnalyticsManager.identityEpoch) return;
    _ensureExposed();
    _attempt?.complete(ProductOutcome.cancelled);
    unawaited(FeedbackPromptPolicy.instance.recordDecision(id));
    setState(() => _dismissed = true);
  }

  /// Opens the quick feedback sheet. Picking an option there submits through
  /// [_submit]; closing the sheet without a choice leaves the prompt as-is.
  Future<void> _openFeedbackSheet() async {
    if (_saving || !_policyClaimed) return;
    await showFeedbackReasonSheet(
      context,
      title: context.l10n.wasThisHelpful,
      population: FeedbackReasonPopulation.summary,
      onSubmit: (value, reason) => _submit(value, reason: reason),
    );
  }

  @override
  void dispose() {
    if (!_responded && !_dismissed && _attempt != null) {
      _attempt!.complete(ProductOutcome.unobserved);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.conversationId == null ||
        widget.conversationId!.isEmpty ||
        _dismissed ||
        _responded ||
        _eligible != true) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return SliverToBoxAdapter(
      child: VisibilityDetector(
        key: ValueKey('summary-feedback-visibility-${widget.conversationId}'),
        onVisibilityChanged: (info) {
          final visible = info.visibleFraction > 0;
          if (visible == _visible || !mounted) return;
          setState(() => _visible = visible);
          if (visible) unawaited(_claimIfVisible());
        },
        child: _buildPrompt(context),
      ),
    );
  }

  Widget _buildPrompt(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.lgAll),
        child: Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.wasThisHelpful,
                style: TextStyle(
                  color: OmiColors.textPrimary,
                  fontSize: 14, // omi-ux-allow: font-size-literal -- pre-existing label style; no 14pt OmiType token
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            OmiButton.secondary(
              key: const ValueKey('summary_feedback_give_feedback'),
              label: context.l10n.feedbackGiveFeedback,
              size: OmiButtonSize.compact,
              // The sheet is a chooser, not work: don't hand its future to
              // OmiButton or the button would spin for as long as it's open.
              onPressed: _saving || !_policyClaimed ? null : () => unawaited(_openFeedbackSheet()),
            ),
            IconButton(
              tooltip: context.l10n.close,
              onPressed: _saving || !_policyClaimed ? null : _dismiss,
              icon: const Icon(Icons.close, size: 18),
              color: OmiColors.textPrimary.withValues(alpha: 0.54),
            ),
          ],
        ),
      ),
    );
  }
}

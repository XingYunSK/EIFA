import 'dart:async';
import 'dart:io';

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
import 'package:omi/pages/conversation_detail/widgets.dart';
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

import 'conversation_screenshots_section.dart';
import 'conversation_section_sources.dart';
import 'recording_scene.dart';
import 'recording_task.dart';
import 'feedback_prompt_policy.dart';
import 'feedback_sheet.dart';
import 'summary_task_recovery.dart';

class SummaryTab extends StatefulWidget {
  final bool reviewEnabled;
  final ValueChanged<String>? onOpenSource;
  final String searchQuery;
  final int currentResultIndex;
  final VoidCallback? onTapWhenSearchEmpty;

  /// Switches the page to the Transcript tab.
  final VoidCallback? onOpenTranscript;

  const SummaryTab(
      {super.key,
      this.reviewEnabled = false,
      this.onOpenSource,
      this.searchQuery = '',
      this.currentResultIndex = -1,
      this.onTapWhenSearchEmpty,
      this.onOpenTranscript});

  @override
  State<SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<SummaryTab> with AutomaticKeepAliveClientMixin {
  bool _isEditing = false;
  int _section = 0;
  final _pendingTasks = <int>{};
  final _pendingSavedTasks = <String>{};
  String? _taskConversationId;
  Future<List<ActionItemWithMetadata>?>? _savedTasks;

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
    if (_section == 1 && _taskConversationId != conversation.id) {
      _taskConversationId = conversation.id;
      _savedTasks = _loadSavedTasks(conversation.id);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (index, label)
                  in (zh ? ['核心纪要', '行动项', '内容大纲'] : ['Minutes', 'Action items', 'Outline']).indexed)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                  child: Semantics(
                    selected: _section == index,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        backgroundColor: _section == index ? HmColors.recordingSelection : HmColors.card,
                        foregroundColor: _section == index ? Colors.black87 : HmColors.textSecondary,
                        shape: const RoundedRectangleBorder(borderRadius: OmiRadius.mdAll),
                      ),
                      onPressed: () {
                        setState(() => _section = index);
                        if (index == 1 && _taskConversationId == conversation.id) {
                          _refreshSavedTasks(conversation.id);
                        }
                      },
                      child: Text(label),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: OmiSpacing.sm),
        if (_section == 1)
          HmCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(zh ? '行动项' : 'Action items', style: HmType.section),
            for (final (index, item) in notes.actionItems.indexed)
              if (!item.deleted) ...[
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.description, style: HmType.body),
                  value: item.completed,
                  onChanged: _pendingTasks.contains(index)
                      ? null
                      : (value) => _setItemState(provider, conversation, index, value ?? false),
                ),
                if (conversation.hasAudio() && widget.onOpenSource != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConversationSectionSourcesButton(
                      heading: item.description,
                      sourceIDs: [
                        ...item.sourceSegmentIds,
                        for (final claim in notes.noteClaims)
                          if (claim.target == '/action_items/${item.sourceIndex ?? index}/description' &&
                              item.description.contains(claim.text))
                            for (final evidence in claim.evidenceSources ?? const [])
                              if (evidence.sourceKind == 'speech' && evidence.sourceRef != null) evidence.sourceRef!,
                      ],
                      transcriptSegments: conversation.transcriptSegments,
                      onOpenSource: widget.onOpenSource!,
                      textButton: true,
                      showTime: true,
                      recordingStart: conversation.startedAt,
                    ),
                  ),
              ],
            FutureBuilder<List<ActionItemWithMetadata>?>(
              key: ValueKey(conversation.id),
              future: _savedTasks,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                final saved = snapshot.data;
                if (saved == null) {
                  return TextButton(
                    onPressed: () => _refreshSavedTasks(conversation.id),
                    child: Text(zh ? '待办读取失败，点此重试' : 'Could not load tasks. Retry'),
                  );
                }
                final embeddedDescriptions = visibleActions.map((item) => item.description.trim()).toSet();
                final extra = saved.where((item) => !embeddedDescriptions.contains(item.description.trim()));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in extra) ...[
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.description, style: HmType.body),
                        value: item.completed,
                        onChanged: item.isLocked || _pendingSavedTasks.contains(item.id)
                            ? null
                            : (value) => _setSavedItemState(conversation.id, item.id, value ?? false),
                      ),
                      if (conversation.hasAudio() && widget.onOpenSource != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ConversationSectionSourcesButton(
                            heading: item.description,
                            sourceIDs: [
                              for (final source in item.provenance ?? const [])
                                if (source.id == conversation.id) ...?source.transcriptSegmentIds,
                            ],
                            transcriptSegments: conversation.transcriptSegments,
                            onOpenSource: widget.onOpenSource!,
                            textButton: true,
                            showTime: true,
                            recordingStart: conversation.startedAt,
                          ),
                        ),
                    ],
                    if (visibleActions.isEmpty && extra.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: OmiSpacing.xs),
                        child: Text(
                          zh
                              ? '行动项来自录音摘要和独立行动提取。当前没有识别到可执行事项，也可以手动添加。'
                              : 'Action items come from the summary and the separate action extractor. None were found in this recording; you can add one manually.',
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
                      child: Text(zh ? '重新提取行动项' : 'Extract action items again'),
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
                  Text(section.heading, style: HmType.cardTitle),
                  if (section.bodyMarkdown.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: OmiSpacing.xs),
                      child: MarkdownBody(
                        data: section.bodyMarkdown,
                        styleSheet: MarkdownStyleSheet(p: HmType.secondary.copyWith(height: 1.45)),
                      ),
                    ),
                  if (conversation.hasAudio() && widget.onOpenSource != null)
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
    routeToPage(context, ConversationDetailPage(conversation: conversation));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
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
          final showSections = Platform.isIOS &&
              conversation != null &&
              !discarded &&
              !conversation.isLocked &&
              conversation.status == ConversationStatus.completed &&
              !_isEditing &&
              widget.searchQuery.isEmpty &&
              !summarySelection.isApp &&
              !provider.isReprocessingOpenConversation;
          final showMinutes = !showSections || _section == 0;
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
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                      sliver: SliverMainAxisGroup(slivers: [
                        // Title and facts live in the page header, shared by every tab.
                        SliverToBoxAdapter(child: SizedBox(height: leadsWithHeading ? 0 : 18)),
                        // Where the transcript and summary were made, when the phone made them.
                        // Redo with Omi Cloud waits on a re-transcription endpoint.
                        if (conversation != null && !discarded)
                          SliverToBoxAdapter(child: OnDeviceProvenanceSection(conversationId: conversation.id)),
                        if (showSections) SliverToBoxAdapter(child: _summarySections(context, conversation, provider)),
                        if (discarded)
                          const SliverToBoxAdapter(child: ReprocessDiscardedWidget())
                        else if (showMinutes)
                          GetAppsWidgets(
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
                              PlatformManager.instance.analytics.editSummaryStarted();
                            },
                            onEditCancelled: (_) {
                              setState(() => _isEditing = false);
                              PlatformManager.instance.analytics.editSummaryCancelled();
                            },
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
                        if (!discarded && conversation != null && conversation.status == ConversationStatus.completed)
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
                        if (conversation != null && !conversation.isLocked && Platform.isIOS)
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

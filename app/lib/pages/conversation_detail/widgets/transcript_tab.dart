import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/pages/chat/chat_route.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/workshop/workshop_page.dart';

import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/conversations.dart' show assignBulkConversationTranscriptSegments;
import 'package:omi/backend/http/api/speaker_labels.dart';
import 'package:omi/backend/http/api_result.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/person.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/pages/capture/widgets/widgets.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_meta.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';
import 'package:omi/pages/conversation_detail/widgets/earlier_voice_matches_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_chip.dart';
import 'package:omi/pages/conversation_detail/widgets/edit_segment_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/name_speaker_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/recording_task.dart';
import 'package:omi/pages/conversation_detail/widgets/speaker_labeling_session_bar.dart';
import 'package:omi/pages/conversation_detail/widgets/speaker_quick_picker.dart';
import 'package:omi/pages/conversation_detail/widgets/speaker_summary_action.dart';
import 'package:omi/pages/conversation_detail/widgets/speaker_tag_outcome.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/people_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/audio/conversation_playback_controller.dart';
import 'package:omi/utils/constants.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/widgets/expandable_text.dart';
import 'package:omi/widgets/speaker_label.dart';
import 'package:omi/widgets/extensions/string.dart';
import 'package:omi/pages/review/widgets/review_question_card.dart';
import 'package:omi/providers/review_provider.dart';

/// The conversation detail's Transcript tab: the speaker-summary action, then the transcript (or
/// the imported text of an external conversation), with segment editing and speaker naming.
class TranscriptWidgets extends StatefulWidget {
  final String searchQuery;
  final int currentResultIndex;
  final VoidCallback? onTapWhenSearchEmpty;
  final Function(TranscriptSegment)? onSegmentTap;
  final ConversationPlaybackController? playbackController;
  final List<Es100HealthSample> heartSamples;
  final DateTime? recordingStartedAt;
  final bool detailCardLayout;
  final ValueListenable<int>? selectTrigger;
  final bool hideInlineSelect;

  const TranscriptWidgets({
    super.key,
    this.searchQuery = '',
    this.currentResultIndex = -1,
    this.onTapWhenSearchEmpty,
    this.onSegmentTap,
    this.playbackController,
    this.heartSamples = const [],
    this.recordingStartedAt,
    this.detailCardLayout = false,
    this.selectTrigger,
    this.hideInlineSelect = false,
  });

  @override
  State<TranscriptWidgets> createState() => _TranscriptWidgetsState();
}

class _TranscriptWidgetsState extends State<TranscriptWidgets> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Follows a tag to its outcome (voice learned or not). Tests and the visual audit provide one
  /// seeded with fake fetchers; the app creates its own.
  SpeakerTagOutcomeController? _ownOutcome;
  late final SpeakerTagOutcomeController _outcome =
      context.read<SpeakerTagOutcomeController?>() ?? (_ownOutcome = SpeakerTagOutcomeController());

  /// Lines chosen to name together; null outside selection mode.
  Set<String>? _selection;

  /// The last person tagged during a labeling pass. Its outcome card waits for Done instead of
  /// interrupting every label.
  ({String personId, String personName, int linesLabeled})? _deferredOutcome;

  @override
  void initState() {
    super.initState();
    widget.selectTrigger?.addListener(_onExternalSelect);
  }

  @override
  void didUpdateWidget(covariant TranscriptWidgets oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectTrigger != widget.selectTrigger) {
      oldWidget.selectTrigger?.removeListener(_onExternalSelect);
      widget.selectTrigger?.addListener(_onExternalSelect);
    }
  }

  void _onExternalSelect() {
    if (!mounted) return;
    final provider = context.read<ConversationDetailProvider>();
    final segments = provider.conversation.transcriptSegments;
    final blocked = segments.isEmpty ||
        segments.any((s) => s.sttProvider?.startsWith('on_device:') == true) ||
        provider.speakerLabelingSessionActive ||
        _selection != null;
    if (!blocked) _beginSelection(provider);
  }

  @override
  void dispose() {
    widget.selectTrigger?.removeListener(_onExternalSelect);
    _ownOutcome?.dispose();
    super.dispose();
  }

  void _beginSelection(ConversationDetailProvider provider) {
    if (!_readyForTranscriptEdit(provider)) return;
    provider.beginSpeakerLabelingSession();
    setState(() => _selection = {});
  }

  void _toggleSelection(TranscriptSegment segment) {
    final selection = _selection;
    if (selection == null) return;
    setState(() {
      if (!selection.remove(segment.id)) selection.add(segment.id);
    });
  }

  void _assignSelection(ConversationDetailProvider provider) {
    final selection = _selection;
    if (selection == null || selection.isEmpty || !_readyForTranscriptEdit(provider)) return;
    final conversation = provider.conversation;
    final lines = conversation.transcriptSegments.where((s) => selection.contains(s.id)).toList();
    if (lines.isEmpty) return;
    showSpeakerQuickPicker(
      context,
      segments: conversation.transcriptSegments,
      onPicked: (personId, personName) {
        final assigned = _startSpeakerAssignment(
          provider,
          conversation.id,
          lines.first.speakerId,
          personId,
          personName,
          [for (final line in lines) line.id],
          false,
        );
        if (assigned && mounted) setState(() => _selection = null);
        return assigned;
      },
    );
  }

  Future<void> _selectedTask(ServerConversation conversation, List<TranscriptSegment> lines) => addRecordingTask(
        context,
        conversationId: conversation.id,
        lines: lines,
        initialDescription: lines.map((line) => line.text).join(' '),
      );

  void _askAboutLines(ServerConversation conversation, List<TranscriptSegment> lines) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    if (lines.length > 24) {
      OmiFeedback.info(context, zh ? '一次最多提问 24 个片段' : 'Ask about up to 24 excerpts at a time');
      return;
    }
    final headline = zh ? '请解释我在录音中选中的这些片段' : 'Explain these selected recording excerpts';
    openChatSheet(
        context,
        ChatPage(
          initialDraft: headline,
          initialChatContext: ChatPageContext(
            type: 'conversation',
            id: conversation.id,
            title: conversation.structured.title,
            segmentIds: lines.map((line) => line.id).toList(growable: false),
          ),
        ));
  }

  /// Done: one summary update for the whole pass, then the outcome of the last tag.
  void _finishLabeling(ConversationDetailProvider provider) {
    OmiHaptics.light();
    setState(() => _selection = null);
    provider.confirmSpeakerLabelingSession();
    final deferred = _deferredOutcome;
    _deferredOutcome = null;
    if (deferred != null) {
      _outcome.follow(
        personId: deferred.personId,
        personName: deferred.personName,
        linesLabeled: deferred.linesLabeled,
      );
    }
  }

  Future<void> _undoLabel(ConversationDetailProvider provider) async {
    OmiHaptics.light();
    final undone = await provider.undoLastSpeakerLabel();
    if (!undone && mounted) OmiFeedback.error(context, context.l10n.failedToSaveCheckConnection);
  }

  void _dismissSearchIfEmpty() {
    FocusScope.of(context).unfocus();
    if (widget.searchQuery.isEmpty) widget.onTapWhenSearchEmpty?.call();
  }

  bool _requireConnection() {
    if (Provider.of<ConnectivityProvider>(context, listen: false).isConnected) return true;
    ConnectivityProvider.showNoInternetDialog(context);
    return false;
  }

  /// Transcript and speaker edits wait while the conversation is being reprocessed (the reprocess replaces the
  /// lines they would change); say so instead of ignoring the tap.
  bool _readyForTranscriptEdit(ConversationDetailProvider provider) {
    if (!provider.loadingReprocessConversation) return _requireConnection();
    OmiFeedback.info(context, context.l10n.waitForReprocessing);
    return false;
  }

  /// What an empty Transcript tab says while its lines may still come: loading, couldn't load
  /// (Try Again), or being processed. Null when the conversation really has no transcript, or
  /// carries imported text instead, which the caller shows.
  Widget? _pendingTranscriptState(
    BuildContext context,
    ConversationDetailProvider provider,
    ServerConversation conversation,
  ) {
    if ((conversation.externalIntegration?.text ?? '').trim().isNotEmpty) return null;
    final l10n = context.l10n;
    final Widget state;
    if (provider.detailLoad == ConversationDetailLoad.loading) {
      state = OmiLoadingState(key: const Key('transcript_loading'), label: l10n.loadingTranscript);
    } else if (provider.detailLoad == ConversationDetailLoad.failed) {
      state = OmiErrorState(
        key: const Key('transcript_load_failed'),
        message: l10n.transcriptLoadFailed,
        onRetry: () => provider.refreshConversation(trackLoad: true),
      );
    } else if (conversation.status == ConversationStatus.processing ||
        conversation.status == ConversationStatus.in_progress ||
        provider.isReprocessingOpenConversation) {
      state = OmiLoadingState(key: const Key('transcript_processing'), label: l10n.processingConversationProgress);
    } else if (conversation.status == ConversationStatus.failed) {
      state = OmiErrorState(
        key: const Key('transcript_processing_failed'),
        message: l10n.conversationProcessingFailedMessage,
        onRetry: provider.loadingReprocessConversation ? null : () => provider.reprocessConversation(),
      );
    } else {
      state = OmiEmptyState(
        key: const Key('transcript_empty'),
        icon: Icons.notes,
        title: l10n.noTranscriptAvailable,
        message: l10n.noTranscriptMessage,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: OmiSpacing.xxl),
      child: state,
    );
  }

  void _editSegmentText(ConversationDetailProvider provider, int segmentIndex) {
    if (!_readyForTranscriptEdit(provider)) return;
    final segments = provider.conversation.transcriptSegments;
    final segment = segments[segmentIndex];
    final people = context.read<PeopleProvider?>()?.people ?? SharedPreferencesUtil().cachedPeople;
    final speakerName = SpeakerNames.forSegments(
      segments,
      people: people,
      l10n: context.l10n,
      unresolved: provider.conversation.speakerResolution?.status == 'unavailable',
    ).forSegment(segment);
    PlatformManager.instance.analytics.editSegmentTextStarted();
    bool saved = false;
    showEditSegmentBottomSheet(
      context,
      segment: segment,
      speakerName: speakerName,
      onSave: (newText) {
        saved = true;
        PlatformManager.instance.analytics.editSegmentTextSaved();
        provider.saveEditingSegmentText(segmentIndex, newText);
      },
      onDismissed: () {
        if (!saved) PlatformManager.instance.analytics.editSegmentTextCancelled();
      },
    );
  }

  void _nameSpeaker(ConversationDetailProvider provider, String segmentId, int speakerId) {
    if (!_readyForTranscriptEdit(provider)) return;
    showNameSpeakerSheet(
      context,
      speakerId: speakerId,
      segmentId: segmentId,
      segments: provider.conversation.transcriptSegments,
      unresolvedSpeakers: provider.conversation.speakerResolution?.status == 'unavailable',
      // The name heads a turn; naming it names that voice's lines, which the sheet lists to uncheck.
      defaultApplyToSpeaker: true,
      onSpeakerAssigned: (speakerId, personId, personName, segmentIds, applyToSpeaker) async {
        return _startSpeakerAssignment(
          provider,
          provider.conversation.id,
          speakerId,
          personId,
          personName,
          segmentIds,
          applyToSpeaker,
        );
      },
      onSpeakerRejected: (kind) async {
        final segment = provider.conversation.transcriptSegments.where((s) => s.id == segmentId).firstOrNull;
        return segment != null && await provider.rejectSpeakerLabel(segment, kind);
      },
    );
  }

  /// "Yes" under a line Omi named by voice: the user's answer for every line from that voice.
  void _confirmSpeakerLabel(ConversationDetailProvider provider, TranscriptSegment segment) {
    final personId = segment.personId;
    if (personId == null || !_readyForTranscriptEdit(provider)) return;
    final name = context.read<PeopleProvider>().people.where((p) => p.id == personId).firstOrNull?.name ?? '';
    OmiHaptics.light();
    _startSpeakerAssignment(provider, provider.conversation.id, segment.speakerId, personId, name, [segment.id], true);
  }

  /// "Not <name>": clears that label from the voice and tells Omi not to match it that way again.
  Future<void> _rejectSpeakerLabel(ConversationDetailProvider provider, TranscriptSegment segment) async {
    if (!_readyForTranscriptEdit(provider)) return;
    OmiHaptics.light();
    final rejected = await provider.rejectSpeakerLabel(segment, SpeakerRejection.notPerson);
    if (!mounted) return;
    rejected
        ? OmiFeedback.confirm(context, context.l10n.speakerTagPromptRejectedToast)
        : OmiFeedback.error(context, context.l10n.failedToSaveCheckConnection);
  }

  void _reviewEarlierMatches(SpeakerTagOutcome outcome) {
    showEarlierVoiceMatchesSheet(
      context,
      personName: outcome.personName,
      matches: outcome.matches,
      onAnswer: (match, same) async {
        final saved = same
            ? await assignBulkConversationTranscriptSegments(
                match.conversationId,
                match.segmentIds,
                personId: outcome.personId,
                speakerId: match.speakerId,
              )
            : await rejectConversationSpeaker(
                match.conversationId,
                match.speakerId,
                SpeakerRejection.notPerson,
                personId: outcome.personId,
              ) is ApiSuccess<ServerConversation>;
        if (saved) _outcome.removeMatch(match);
        return saved;
      },
    );
  }

  bool _startSpeakerAssignment(
    ConversationDetailProvider provider,
    String conversationId,
    int speakerId,
    String personId,
    String personName,
    List<String> segmentIds,
    bool applyToSpeaker,
  ) {
    final peopleProvider = context.read<PeopleProvider>();
    if (provider.conversationOrNull?.id != conversationId || provider.loadingReprocessConversation) return false;
    // Every label joins a labeling pass, so the summary updates once at Done, not after each pause.
    provider.beginSpeakerLabelingSession();
    final newPerson = personId.isEmpty;
    final temporaryId = newPerson ? 'optimistic-person:${DateTime.now().microsecondsSinceEpoch}' : null;
    if (temporaryId != null) {
      peopleProvider.addOptimisticPerson(
        Person(id: temporaryId, name: personName, createdAt: DateTime.now(), updatedAt: DateTime.now()),
      );
    }
    var resolvedId = personId;
    final pending = provider.startSpeakerAssignment(
      segmentIds,
      temporaryId ?? personId,
      speakerId: applyToSpeaker ? speakerId : null,
      expectedConversationId: conversationId,
      createPerson: newPerson ? () async => (await peopleProvider.createPersonProvider(personName))?.id : null,
      onReconciled: (id) {
        resolvedId = id;
        if (temporaryId != null) peopleProvider.removeOptimisticPerson(temporaryId);
      },
      onFailed: () {
        if (temporaryId != null) peopleProvider.removeOptimisticPerson(temporaryId);
        if (!mounted) return;
        OmiFeedback.error(
          context,
          context.l10n.failedToSaveCheckConnection,
          actionLabel: context.l10n.retry,
          onAction: () => _startSpeakerAssignment(
            provider,
            conversationId,
            speakerId,
            resolvedId,
            personName,
            segmentIds,
            applyToSpeaker,
          ),
        );
      },
    );
    if (pending == null) {
      if (temporaryId != null) peopleProvider.removeOptimisticPerson(temporaryId);
      return false;
    }
    final linesLabeled = applyToSpeaker
        ? provider.conversation.transcriptSegments.where((s) => s.speakerId == speakerId).length
        : segmentIds.length;
    unawaited(
      pending.then((saved) {
        if (temporaryId != null) peopleProvider.removeOptimisticPerson(temporaryId);
        if (saved) {
          PlatformManager.instance.analytics.taggedSegment(resolvedId == 'user' ? 'User' : 'User Person');
          if (mounted && resolvedId != 'user' && provider.conversationOrNull?.id == conversationId) {
            if (provider.speakerLabelingSessionActive) {
              _deferredOutcome = (personId: resolvedId, personName: personName, linesLabeled: linesLabeled);
            } else {
              _outcome.follow(personId: resolvedId, personName: personName, linesLabeled: linesLabeled);
            }
          }
        }
      }),
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Listener(
      onPointerDown: (_) => _dismissSearchIfEmpty(),
      child: GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.translucent,
        onTap: _dismissSearchIfEmpty,
        child: Consumer<ConversationDetailProvider>(
          builder: (context, provider, child) {
            final conversation = provider.conversation;
            final segments = conversation.transcriptSegments;
            final photos = conversation.photos;

            if (segments.isEmpty && photos.isEmpty) {
              final pending = _pendingTranscriptState(context, provider, conversation);
              if (pending != null) return pending;
              return Padding(
                padding: const EdgeInsets.only(top: OmiSpacing.xxl),
                child: ExpandableTextWidget(
                  text: (conversation.externalIntegration?.text ?? '').decodeString,
                  maxLines: 1000,
                  linkColor: OmiColors.textSecondary,
                  style: OmiType.subhead.copyWith(color: OmiColors.textSecondary, height: 1.3),
                  toggleExpand: provider.toggleIsTranscriptExpanded,
                  isExpanded: provider.isTranscriptExpanded,
                ),
              );
            }

            final selection = _selection;
            final selectedLines = selection == null
                ? const <TranscriptSegment>[]
                : segments.where((line) => selection.contains(line.id)).toList();
            final zh = Localizations.localeOf(context).languageCode == 'zh';
            return Column(
              children: [
                SpeakerSummaryAction(provider: provider),
                if (provider.speakerLabelingSessionActive || selection != null)
                  SpeakerLabelingSessionBar(
                    linesRelabeled: provider.speakerLabelingSessionLineCount,
                    selectedCount: selection?.length,
                    onDone: () => _finishLabeling(provider),
                    onSelect: () => _beginSelection(provider),
                    onCancelSelection: () => setState(() => _selection = null),
                    onAssign: () => _assignSelection(provider),
                    onUndo: provider.canUndoSpeakerLabel ? () => _undoLabel(provider) : null,
                  ),
                if (Theme.of(context).platform == TargetPlatform.iOS && selectedLines.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () => OmiClipboard.copy(
                            context,
                            selectedLines.map((line) => line.text).join('\n'),
                            what: context.l10n.transcript,
                          ),
                          child: Text(context.l10n.copy),
                        ),
                        TextButton(
                          onPressed: () => _selectedTask(conversation, selectedLines),
                          child: Text(zh ? '加入待办' : 'Add task'),
                        ),
                        TextButton(
                          onPressed: () => _askAboutLines(conversation, selectedLines),
                          child: Text(zh ? '提问' : 'Ask'),
                        ),
                        TextButton(
                          onPressed: () {
                            if (selectedLines.length > 8 ||
                                selectedLines.any((line) =>
                                    line.id.isEmpty ||
                                    line.text.trim().isEmpty ||
                                    !line.start.isFinite ||
                                    !line.end.isFinite ||
                                    line.start < 0 ||
                                    line.end <= line.start)) {
                              OmiFeedback.error(
                                  context,
                                  zh
                                      ? '请选择 1 至 8 段有原文和时间的录音'
                                      : 'Select 1–8 excerpts with text and a valid time range.');
                              return;
                            }
                            if (selectedLines.any((line) => line.text.trim().runes.length > 8000)) {
                              OmiFeedback.error(
                                context,
                                zh ? '单个片段不能超过 8000 字，请选择较短的原文' : 'Choose excerpts under 8,000 characters each.',
                              );
                              return;
                            }
                            openWorkshopRecording(
                              context,
                              conversation.id,
                              selectedLines.map((line) => line.id).toList(growable: false),
                              selectedLines.map((line) => line.text).join('\n\n'),
                            );
                          },
                          child: Text(zh ? '成稿' : 'Write a draft'),
                        ),
                      ],
                    ),
                  ),
                ListenableBuilder(
                  listenable: _outcome,
                  builder: (context, _) {
                    final outcome = _outcome.outcome;
                    if (outcome == null) return const SizedBox.shrink();
                    return SpeakerTagOutcomeCard(
                      outcome: outcome,
                      onClose: _outcome.dismiss,
                      onReview: () => _reviewEarlierMatches(outcome),
                    );
                  },
                ),
                Expanded(
                  child: widget.playbackController == null
                      ? _buildTranscript(null)
                      : _PlaybackFollowScope(
                          controller: widget.playbackController!,
                          builder: (context) => _buildTranscript(widget.playbackController),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTranscript(ConversationPlaybackController? controller) {
    return Consumer<ConversationDetailProvider>(
      builder: (context, provider, child) {
        final conversation = provider.conversation;
        final segments = conversation.transcriptSegments;
        final photos = conversation.photos;
        final heart = widget.heartSamples;
        final origin = widget.recordingStartedAt;
        final peak = heart.isEmpty ? null : heart.reduce((a, b) => b.value >= a.value ? b : a);
        final featured = conversation.structured.isHighlight && peak != null && origin != null
            ? selectRecordingHighlight(
                conversation,
                preferredOffset: peak.timestamp - origin.millisecondsSinceEpoch / 1000,
              )
            : null;
        // Review's "Who said this?" for this conversation sits above the lines it asks about.
        final reviewQuestion = context.watch<ReviewProvider?>()?.speakerQuestionIn(conversation.id);
        controller?.updateSegments(segments);
        return getTranscriptWidget(
          false,
          segments,
          photos,
          null,
          conversationId: conversation.id,
          horizontalMargin: false,
          topMargin: false,
          canDisplaySeconds: provider.canDisplaySeconds,
          isConversationDetail: true,
          unresolvedSpeakers: conversation.speakerResolution?.status == 'unavailable',
          bottomMargin: 150,
          searchQuery: widget.searchQuery,
          currentResultIndex: widget.currentResultIndex,
          onTapWhenSearchEmpty: widget.onTapWhenSearchEmpty,
          onSegmentTap: widget.onSegmentTap,
          onEditSegmentText: (segmentIndex) => _editSegmentText(provider, segmentIndex),
          editSegment: segments.any((s) => s.sttProvider?.startsWith('on_device:') == true)
              ? null
              : (segmentId, speakerId) => _nameSpeaker(provider, segmentId, speakerId),
          onConfirmSpeakerLabel: (segment) => _confirmSpeakerLabel(provider, segment),
          onRejectSpeakerLabel: (segment) => _rejectSpeakerLabel(provider, segment),
          startedAt: conversation.startedAt ?? conversation.createdAt,
          detailBuilder: _heartRateForSegment,
          footerBuilder: featured == null
              ? null
              : (context, segment) => _highlightFooter(context, segment, conversation.id, featured),
          detailCardLayout: widget.detailCardLayout,
          leadingItems: [
            if (segments.isNotEmpty)
              _TranscriptHeading(
                conversation: conversation,
                onSelect: widget.hideInlineSelect ||
                        segments.any((s) => s.sttProvider?.startsWith('on_device:') == true) ||
                        provider.speakerLabelingSessionActive ||
                        _selection != null
                    ? null
                    : () => _beginSelection(provider),
              ),
            if (segments.isNotEmpty && reviewQuestion != null)
              ReviewQuestionCard(item: reviewQuestion, margin: const EdgeInsets.only(bottom: OmiSpacing.md)),
          ],
          leadingItemIds: [
            if (segments.isNotEmpty) 'transcript-heading',
            if (segments.isNotEmpty && reviewQuestion != null) 'review-question-${reviewQuestion.itemId}',
          ],
          currentSegmentId: controller?.currentSegmentId,
          highlightedSegment: controller?.highlightedSegment,
          followTargetSegmentId: controller?.followTargetSegmentId,
          // Follow while the reader hasn't taken the scroll back AND playback
          // is either running or a fresh explicit request (line tap, scrub,
          // Play, back-to-current) asks for it — an idle first open does not.
          followCurrentSegment:
              controller != null && controller.isFollowing && (controller.isPlaying || controller.followRequest > 0),
          playbackFollowRequest: controller?.followRequest ?? 0,
          onUserScroll: controller?.suspendFollowing,
          onTopVisibleSegmentChanged: controller?.readerMovedTo,
          selectedSegmentIds: _selection,
          onToggleSegmentSelection: _toggleSelection,
        );
      },
    );
  }

  Widget? _highlightFooter(
    BuildContext context,
    TranscriptSegment segment,
    String conversationId,
    RecordingHighlight featured,
  ) {
    if (segment.id != featured.segment.id) return null;
    final reason = featured.reason.trim();
    return Row(
      children: [
        const Icon(Icons.multiline_chart_rounded, size: 16, color: HmColors.success),
        const SizedBox(width: OmiSpacing.xs),
        Expanded(
          child: Text(
            reason.isEmpty ? context.l10n.highlights : '${context.l10n.highlights} · $reason',
            style: HmType.secondary.copyWith(color: HmColors.success),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (featured.segmentIds.every((id) => id.isNotEmpty))
          RecordingDraftButton(
            conversationId: conversationId,
            segmentIds: featured.segmentIds,
            excerpt: featured.segment.text,
            buttonIcon: const Icon(Icons.auto_awesome_rounded, size: 16),
            buttonStyle: TextButton.styleFrom(foregroundColor: HmColors.primary, padding: EdgeInsets.zero),
          ),
      ],
    );
  }

  Widget? _heartRateForSegment(BuildContext context, TranscriptSegment segment) {
    final startedAt = widget.recordingStartedAt;
    if (startedAt == null ||
        !segment.start.isFinite ||
        !segment.end.isFinite ||
        segment.start < 0 ||
        segment.end < segment.start) {
      return null;
    }
    final target = startedAt.millisecondsSinceEpoch / 1000 + segment.start;
    Es100HealthSample? reading;
    for (final sample in widget.heartSamples) {
      if (sample.timestamp <= target && target - sample.timestamp < Duration.secondsPerMinute) reading = sample;
    }
    if (reading == null) return null;
    return Semantics(
      label: context.l10n.es100LatestHeartRate,
      value: '${reading.value} BPM',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.favorite, size: 14, color: HmColors.recordingPeak),
          const SizedBox(width: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${reading.value} '),
                const TextSpan(text: 'BPM'),
              ],
            ),
            style: HmType.unit.copyWith(color: HmColors.recordingPeak),
          ),
        ],
      ),
    );
  }
}

/// "Transcript · 2 speakers" over the lines (Omi v8 transcript heading): how many voices took part,
/// counting the owner once. The length is in the header's date chip, so it is not repeated here.
class _TranscriptHeading extends StatelessWidget {
  const _TranscriptHeading({required this.conversation, this.onSelect});

  final ServerConversation conversation;

  /// "Select": choose several lines and name their speaker at once. Null hides it (already labeling).
  final VoidCallback? onSelect;

  /// Missing or uncountable resolution omits the count, matching the header chip's uncounted
  /// "others" rule.
  static int? _speakerCount(ServerConversation conversation, List<Person> people, String you) {
    if (conversation.transcriptSegments.any((s) => s.sttProvider?.startsWith('on_device:') == true)) return null;
    final participants = ConversationDetailMeta.participants(conversation.transcriptSegments,
        you: you, personName: (id) => personById(people, id)?.name, speakers: conversation.speakerResolution);
    if (participants.uncounted) return null;
    final count = participants.named.length + participants.unnamed;
    return count == 0 ? null : count;
  }

  static bool _hasUnnamedVoice(ServerConversation conversation, List<Person> people) {
    if (conversation.speakerResolution?.status != 'unavailable') return false;
    return conversation.transcriptSegments.any((segment) {
      if (segment.isUser || segment.speakerId == omiSpeakerId) return false;
      final person = personById(people, segment.personId);
      return person == null || person.name.trim().isEmpty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final people = context.watch<PeopleProvider?>()?.people ?? SharedPreferencesUtil().cachedPeople;
    final count = _speakerCount(conversation, people, l10n.you);
    final label = [l10n.transcript, if (count != null) l10n.transcriptSpeakerCount(count)].join(' · ');
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final unnamedVoice = _hasUnnamedVoice(conversation, people);
    if (ios && onSelect == null && !unnamedVoice) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: ios ? 6 : 18, bottom: ios ? 8 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!ios || onSelect != null)
            Row(
              mainAxisAlignment: ios ? MainAxisAlignment.end : MainAxisAlignment.start,
              children: [
                if (!ios)
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConversationDetailChip(
                        key: const Key('conversation_transcript_heading'),
                        icon: const Icon(Icons.notes),
                        label: label,
                      ),
                    ),
                  ),
                if (onSelect != null)
                  OmiButton.tertiary(
                    key: const Key('transcript_select_lines'),
                    label: l10n.selectOption,
                    icon: Icons.checklist,
                    size: OmiButtonSize.compact,
                    onPressed: onSelect,
                  ),
              ],
            ),
          if (unnamedVoice)
            InkWell(
              key: const Key('transcript_unresolved_speakers_notice'),
              onTap: () => showOmiSheet<void>(
                context: context,
                title: context.l10n.unresolvedSpeakersTitle,
                builder: (sheetContext) => SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: OmiSpacing.md),
                    child: Text(
                      sheetContext.l10n.unresolvedSpeakersMessage,
                      style: OmiType.subhead.copyWith(color: OmiColors.textSecondary),
                    ),
                  ),
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    l10n.unresolvedSpeakersNotice,
                    style: OmiType.footnote.copyWith(color: OmiColors.textSecondary),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rebuilds the transcript when playback follow changes, and not when a reader
/// scroll only moves the highlighted line. That highlight is [ConversationPlaybackController.highlightedSegment].
class _PlaybackFollowScope extends StatefulWidget {
  const _PlaybackFollowScope({required this.controller, required this.builder});

  final ConversationPlaybackController controller;
  final WidgetBuilder builder;

  @override
  State<_PlaybackFollowScope> createState() => _PlaybackFollowScopeState();
}

class _PlaybackFollowScopeState extends State<_PlaybackFollowScope> {
  late bool _playing;
  late bool _following;
  late int _followRequest;
  late String? _followTarget;

  @override
  void initState() {
    super.initState();
    _capture();
    widget.controller.addListener(_onController);
  }

  @override
  void didUpdateWidget(_PlaybackFollowScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      _capture();
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    super.dispose();
  }

  void _capture() {
    final controller = widget.controller;
    _playing = controller.isPlaying;
    _following = controller.isFollowing;
    _followRequest = controller.followRequest;
    _followTarget = controller.followTargetSegmentId;
  }

  void _onController() {
    if (!mounted) return;
    final controller = widget.controller;
    final followActive = controller.isFollowing && (controller.isPlaying || controller.followRequest > 0);
    final transportChanged = controller.isPlaying != _playing ||
        controller.isFollowing != _following ||
        controller.followRequest != _followRequest;
    final targetChanged = followActive && controller.followTargetSegmentId != _followTarget;
    if (!transportChanged && !targetChanged) return;
    setState(_capture);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

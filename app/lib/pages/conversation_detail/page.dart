import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_provider_utilities/flutter_provider_utilities.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/backend/http/api/messages.dart' show ChatPageContext;
import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/chat/chat_route.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/pages/conversations/conversation_action_analytics.dart';
import 'package:omi/pages/conversations/conversation_actions.dart';
import 'package:omi/pages/workshop/workshop_page.dart';
import 'package:omi/pages/paywall/value_moment_paywall.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/integration_provider.dart';
import 'package:omi/providers/people_provider.dart';
import 'package:omi/providers/usage_provider.dart';
import 'package:omi/pages/settings/integrations_page.dart' show IntegrationApp, IntegrationsPage;
import 'package:omi/services/audio_download_service.dart';
import 'package:omi/services/experiments/summary_generation_gate.dart';
import 'package:omi/services/siri_integration.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/audio/conversation_playback_controller.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/logger.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/utils/analytics/product_telemetry.dart';
import 'package:omi/utils/analytics/analytics_manager.dart';
import 'package:omi/utils/conversations/capture_groups.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/utils/share_sheet.dart';
import 'package:omi/widgets/conversation_bottom_bar.dart';
import 'package:omi/widgets/extensions/string.dart';
import 'conversation_detail_provider.dart';
import 'conversation_summary_selection.dart';
import 'share.dart';
import 'test_prompts.dart';
import 'widgets/audio_download_progress_sheet.dart';
import 'capture_group_separation.dart';
import 'widgets/calendar_event_sheets.dart';
import 'widgets/capture_recordings.dart';
import 'widgets/conversation_actions_sheet.dart';
import 'widgets/conversation_share_sheet.dart';
import 'widgets/conversation_activity_strip.dart';
import 'widgets/conversation_detail_header.dart';
import 'widgets/conversation_detail_tabs.dart';
import 'widgets/conversation_graph_status.dart';
import 'widgets/detail_search_bar.dart';
import 'widgets/summary_tab.dart';
import 'widgets/ask_agent_sheet.dart';
import 'widgets/share_card_studio.dart';
import 'widgets/share_to_contacts_sheet.dart';
import 'widgets/summarized_apps_sheet.dart';
import 'widgets/summary_template_catalog.dart';
import 'widgets/transcript_tab.dart';
import 'package:omi/pages/held_audio/processing_backlog_view.dart';

/// Offset of the floating bottom bar from the bottom of the screen.
///
/// 32pt is the bar's resting position and already clears the iPhone home
/// indicator. Android 16 draws a 3-button navigation bar up to 48dp tall over
/// this edge-to-edge body, which covered the lower part of the bar's buttons,
/// so the bar never sits lower than the inset the window reports.
double detailFloatingBarBottom(double bottomSystemInset) => math.max(32, bottomSystemInset);

/// Height of the floating bottom bar (Ask Omi, or the player and Ask button).
const double detailFloatingBarHeight = 56;

/// How far above the safe area a toast must float to clear the floating bottom bar.
double detailToastClearance(double bottomSystemInset) =>
    detailFloatingBarBottom(bottomSystemInset) + detailFloatingBarHeight - bottomSystemInset;

/// Chooses the first useful detail tab for a conversation.
///
/// A caller-supplied tab is authoritative: search deep links use it to
/// preserve the user's context. When no tab was requested, a completed
/// conversation with transcript text but no generated summary opens on the
/// transcript so retained fragment data is immediately visible.
ConversationTab conversationDetailInitialTab(ServerConversation conversation, {ConversationTab? requested}) {
  if (requested != null) return requested;
  if (conversation.processingDeferred) return ConversationTab.transcript;
  if (conversation.status != ConversationStatus.completed) return ConversationTab.summary;

  final hasTranscript = conversation.transcriptSegments.any((segment) => segment.text.trim().isNotEmpty);
  final hasSummary = ConversationSummarySelection.select(conversation).kind != ConversationSummaryKind.empty;
  return hasTranscript && !hasSummary ? ConversationTab.transcript : ConversationTab.summary;
}

/// Tab indices of the detail page, in the order the tab row shows them (v3: Summary, Transcript).
const int _summaryTabIndex = 0;
const int _transcriptTabIndex = 1;

/// Whether the overflow menu shows developer tools (Copy Conversation ID, Test Prompt): debug
/// builds, or Developer Settings → Conversation Developer Tools (`devModeEnabled`).
@visibleForTesting
bool conversationDetailShowsDeveloperTools() => kDebugMode || SharedPreferencesUtil().devModeEnabled;

class ConversationDetailPage extends StatefulWidget {
  final ServerConversation conversation;

  /// Kept for existing callers; it no longer changes navigation (back always pops).
  final bool isFromOnboarding;
  final bool openShareToContactsOnLoad;

  /// Null lets the page choose the first useful tab after detail hydration.
  /// A non-null value preserves an explicit deep link or navigation context.
  final ConversationTab? initialTab;

  /// When set (e.g. from search match snippet), open transcript and play this moment.
  final double? initialSeekStart;
  final double? initialSeekEnd;
  final String? initialSegmentId;
  final bool stopAtInitialSeekEnd;

  /// Resolve the health chart's recording-start marker after the transcript loads.
  final bool playRecordingStartMarker;
  final DateTime? recordingMarkerAt;
  final Es100HealthController? health;
  final List<ServerConversation> es100Chapters;

  @visibleForTesting
  final Future<WikiConversationSyncResult> Function(String conversationId)? syncConversationToWiki;

  const ConversationDetailPage({
    super.key,
    this.isFromOnboarding = false,
    required this.conversation,
    this.openShareToContactsOnLoad = false,
    this.initialTab,
    this.initialSeekStart,
    this.initialSeekEnd,
    this.initialSegmentId,
    this.stopAtInitialSeekEnd = false,
    this.playRecordingStartMarker = false,
    this.recordingMarkerAt,
    this.health,
    this.es100Chapters = const [],
    this.syncConversationToWiki,
  });

  @override
  State<ConversationDetailPage> createState() => ConversationDetailPageState();
}

class ConversationDetailPageState extends State<ConversationDetailPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final scaffoldKey = GlobalKey<ScaffoldState>();
  final focusTitleField = FocusNode();
  final focusOverviewField = FocusNode();
  final GlobalKey _shareButtonKey = GlobalKey();
  TabController? _controller;
  ConversationTab selectedTab = ConversationTab.summary;

  // Callback to seek audio to transcript segment (start, end) in wall seconds
  ConversationSegmentPlayer? _seekToSegmentCallback;

  // Page-owned playback state: the bar's player reports into it, the transcript
  // highlights and follows from it.
  late final ConversationPlaybackController _playbackController;

  /// Held for dispose, when the page can no longer look the provider up.
  late final ConversationDetailProvider _detailProvider;
  bool _isSharing = false;
  bool _reviewInterrupted = false;
  bool _isTogglingStarred = false;
  bool _isDownloadingAudio = false;
  bool _isWritingWiki = false;
  bool _providerInitialized = false;
  bool _didInitialSeek = false;
  bool _hasExplicitTabSelection = false;
  bool _resultViewedRecorded = false;

  /// When the summary of this conversation first showed; leaving after [ValueMomentPaywall.summaryDwell]
  /// is the first-summary moment.
  DateTime? _summaryShownAt;

  // Search functionality
  bool _isSearching = false;
  final ValueNotifier<int> _transcriptSelectTrigger = ValueNotifier<int>(0);
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  int _currentSearchIndex = 0;
  int _totalSearchResults = 0;
  final List<(Timer, Completer<void>)> _ownedDelays = [];
  final _separation = CaptureGroupSeparationController();

  void _updateSearchResults() {
    if (_searchQuery.isEmpty) {
      _totalSearchResults = 0;
      _currentSearchIndex = 0;
      return;
    }

    final provider = Provider.of<ConversationDetailProvider>(context, listen: false);
    final query = _searchQuery.toLowerCase();
    int countIn(String text) {
      int count = 0;
      int index = 0;
      while ((index = text.indexOf(query, index)) != -1) {
        count++;
        index += query.length;
      }
      return count;
    }

    int count = 0;
    if (selectedTab == ConversationTab.transcript) {
      for (var segment in provider.conversation.transcriptSegments) {
        count += countIn(segment.text.toLowerCase());
      }
    } else if (selectedTab == ConversationTab.summary) {
      final summarySelection = provider.getSummarySelection();
      if (summarySelection.content.isNotEmpty) {
        count += countIn(summarySelection.content.decodeString.toLowerCase());
      }
    }

    _totalSearchResults = count;
    _currentSearchIndex = count > 0 ? 1 : 0;
  }

  void _navigateSearch(bool next) {
    if (_totalSearchResults == 0) return;

    setState(() {
      if (next) {
        _currentSearchIndex = _currentSearchIndex >= _totalSearchResults ? 1 : _currentSearchIndex + 1;
      } else {
        _currentSearchIndex = _currentSearchIndex <= 1 ? _totalSearchResults : _currentSearchIndex - 1;
      }
    });
  }

  int getCurrentResultIndexForHighlighting() {
    return _currentSearchIndex - 1;
  }

  void _closeSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchController.clear();
      _totalSearchResults = 0;
      _currentSearchIndex = 0;
      _searchFocusNode.unfocus();
    });
  }

  void _closeSearchIfEmpty() {
    if (_isSearching && _searchQuery.isEmpty) _closeSearch();
  }

  static ConversationTab _tabForIndex(int index) => switch (index) {
        _transcriptTabIndex => ConversationTab.transcript,
        _ => ConversationTab.summary,
      };

  static int _indexForTab(ConversationTab tab) => switch (tab) {
        ConversationTab.transcript => _transcriptTabIndex,
        ConversationTab.summary || ConversationTab.tasks => _summaryTabIndex,
      };

  void _openTranscriptTab() {
    _hasExplicitTabSelection = true;
    setState(() => selectedTab = ConversationTab.transcript);
    _controller?.animateTo(_transcriptTabIndex);
  }

  final _recordingHeaderScroll = ScrollController();
  bool _transcriptWasActive = false;
  Es100HealthController? _ownedHealth;

  Es100HealthController? get _recordingHealth {
    if (defaultTargetPlatform != TargetPlatform.iOS) return null;
    return widget.health ??
        context.read<Es100HealthSession?>()?.controller ??
        (_ownedHealth ??= Es100HealthController());
  }

  void _showTranscriptContent() {
    if (!mounted || selectedTab != ConversationTab.transcript || !_recordingHeaderScroll.hasClients) return;
    final position = _recordingHeaderScroll.position;
    if (!position.hasContentDimensions || position.pixels >= position.maxScrollExtent) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(position.maxScrollExtent);
    } else {
      unawaited(position.animateTo(
        position.maxScrollExtent,
        duration: const Duration(milliseconds: 230),
        curve: Curves.easeOutCubic,
      ));
    }
  }

  /// Brings the Summary tab forward. A reprocess started elsewhere (the ⋯ menu on Transcript,
  /// a failed-transcript retry) shows its progress and, with the v2 gate, its failure card there.
  void _openSummaryTab() {
    _hasExplicitTabSelection = true;
    setState(() => selectedTab = ConversationTab.summary);
    _controller?.animateTo(_summaryTabIndex);
  }

  void _createTabController({required int initialIndex}) {
    _controller = TabController(
      length: 2,
      vsync: this,
      initialIndex: initialIndex == _transcriptTabIndex ? _transcriptTabIndex : _summaryTabIndex,
    );
    _controller!.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    final tab = _tabForIndex(_controller!.index);
    if (tab == selectedTab) return;
    if (tab == ConversationTab.tasks && _isSearching) _closeSearch();
    setState(() {
      selectedTab = tab;
      PlatformManager.instance.analytics.conversationDetailTabChanged(switch (tab) {
        ConversationTab.transcript => 'Transcript',
        ConversationTab.summary => 'Summary',
        ConversationTab.tasks => 'Tasks',
      });
      if (_searchQuery.isNotEmpty) _updateSearchResults();
    });
  }

  @override
  void initState() {
    super.initState();
    _detailProvider = context.read<ConversationDetailProvider>();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      SiriIntegration.instance.setCurrentScreen("/conversation/${widget.conversation.id}", widget.conversation.id),
    );
    unawaited(SiriIntegration.instance.donateUiAction('conversation', widget.conversation.id));
    unawaited(SummaryGenerationV2Gate.refresh());

    // The supplied conversation can be a list projection whose app results
    // are hydrated after the first frame. Start on Summary, then select the
    // transcript only once the final summary state is known.
    _playbackController = ConversationPlaybackController()..updateSegments(widget.conversation.transcriptSegments);
    _createTabController(initialIndex: _indexForTab(widget.initialTab ?? ConversationTab.summary));
    selectedTab = _tabForIndex(_controller!.index);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      final provider = Provider.of<ConversationDetailProvider>(context, listen: false);
      final conversationProvider = Provider.of<ConversationProvider>(context, listen: false);
      final identityEpoch = AnalyticsManager.identityEpoch;

      // Ensure the provider has the conversation data from the widget parameter
      provider.setCachedConversation(widget.conversation);
      _providerInitialized = true;

      // Find the proper date and index for this conversation in the grouped conversations
      final result = conversationProvider.getConversationDateAndIndex(widget.conversation);
      if (result != null) {
        final (date, _) = result;
        provider.updateConversation(widget.conversation.id, date);
      } else {
        final effectiveDate = widget.conversation.startedAt ?? widget.conversation.createdAt;
        provider.selectedDate = conversationLocalDayKey(effectiveDate);
      }

      await provider.initConversation();
      _recordResultViewed(provider, identityEpoch);
      final opened = provider.conversation;
      if (_awaitsTranscript(opened) ||
          (widget.playRecordingStartMarker && !opened.isLocked && opened.transcriptSegments.isEmpty)) {
        // Opened from a copy without its lines (a search hit, a locked-then-unlocked row): fetch the
        // full conversation and let the Transcript tab say it is loading, or offer Try Again.
        unawaited(
          provider.refreshConversation(trackLoad: true).then((_) {
            if (!mounted || identityEpoch != AnalyticsManager.identityEpoch) return;
            _selectInitialTabIfNeeded(provider.conversation);
            _recordResultViewed(provider, identityEpoch);
          }),
        );
      } else if (provider.conversation.transcriptCarried) {
        // The lines on screen were kept across a list refresh and may be stale: re-read quietly.
        unawaited(provider.refreshConversation());
      } else if (provider.conversation.appResults.isEmpty) {
        final conversationId = provider.conversation.id;
        if (conversationProvider.getConversationDateAndIndexById(conversationId) != null) {
          // The initial list payload is enough to render the detail page. Fill
          // in omitted app results after the first usable frame instead of
          // holding the destination's startup sequence on this request. The
          // provider re-locates the conversation by ID after the await because
          // refreshes can reorder or replace the grouped list meanwhile.
          unawaited(_refreshDetailsAndSelectInitialTab(conversationProvider, provider, conversationId, identityEpoch));
        } else {
          provider.updateConversation(provider.conversation.id, provider.selectedDate);
          _selectInitialTabIfNeeded(provider.conversation);
        }
      } else {
        _selectInitialTabIfNeeded(provider.conversation);
        if (widget.es100Chapters.length > 1) {
          // Silently pick up whole-recording template results synced across sibling chapters.
          unawaited(provider.refreshConversation());
        }
      }

      // Auto-open share to contacts sheet if requested (from important conversation notification)
      if (widget.openShareToContactsOnLoad && mounted) {
        // Small delay to ensure the page is fully rendered
        await _delay(const Duration(milliseconds: 500));
        if (mounted) {
          _showShareToContactsBottomSheet();
        }
      }
    });
  }

  /// A conversation whose lines should exist but are not in the copy the page opened with.
  static bool _awaitsTranscript(ServerConversation conversation) =>
      conversation.transcriptSegments.isEmpty &&
      conversation.photos.isEmpty &&
      conversation.externalIntegration == null &&
      !conversation.isLocked &&
      !conversation.discarded;

  void _recordResultViewed(ConversationDetailProvider provider, int identityEpoch) {
    if (_resultViewedRecorded || !mounted || identityEpoch != AnalyticsManager.identityEpoch) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_resultViewedRecorded || !mounted || identityEpoch != AnalyticsManager.identityEpoch) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      final conversation = provider.conversationOrNull;
      if (conversation == null ||
          conversation.id.isEmpty ||
          conversation.id != widget.conversation.id ||
          !_hasRenderedDetailContent(provider)) {
        return;
      }
      _resultViewedRecorded = true;
      final usage = context.read<UsageProvider?>();
      if (selectedTab == ConversationTab.summary &&
          (usage == null || ValueMomentPaywall.mayOffer(usage, PaywallMoment.ahaFirstSummary))) {
        _summaryShownAt = DateTime.now();
      }
      ProductTelemetry.instance.value(
        ProductValue.resultViewed,
        surface: ProductSurface.conversationDetail,
        objectId: RecordReference.fromId(conversation.id),
      );
    });
  }

  bool _hasRenderedDetailContent(ConversationDetailProvider provider) {
    final conversation = provider.conversationOrNull;
    if (conversation == null) return false;
    return switch (selectedTab) {
      ConversationTab.transcript => conversation.transcriptSegments.any((segment) => segment.text.trim().isNotEmpty),
      ConversationTab.summary => provider.getSummarySelection().content.trim().isNotEmpty,
      ConversationTab.tasks => conversation.structured.actionItems.any((item) => !item.deleted),
    };
  }

  Future<void> _refreshDetailsAndSelectInitialTab(
    ConversationProvider conversationProvider,
    ConversationDetailProvider provider,
    String conversationId,
    int identityEpoch,
  ) async {
    if (identityEpoch != AnalyticsManager.identityEpoch) return;
    try {
      await conversationProvider.updateSearchedConvoDetails(conversationId);
    } catch (_) {
      // The list projection is still valid enough to render. Apply the same
      // fallback selection below if the detail refresh is unavailable.
    }
    if (!mounted ||
        identityEpoch != AnalyticsManager.identityEpoch ||
        provider.conversationOrNull?.id != conversationId) {
      return;
    }
    provider.updateConversation(conversationId, provider.selectedDate);
    _selectInitialTabIfNeeded(provider.conversation);
    _recordResultViewed(provider, identityEpoch);
  }

  void _selectInitialTabIfNeeded(ServerConversation conversation) {
    if (!mounted || widget.initialTab != null || _hasExplicitTabSelection || _controller?.index != _summaryTabIndex) {
      return;
    }
    if (conversationDetailInitialTab(conversation) != ConversationTab.transcript) return;
    setState(() {
      selectedTab = ConversationTab.transcript;
    });
    _controller?.animateTo(_transcriptTabIndex);
  }

  /// Backgrounding the app ends a speaker-labeling pass like Done: one summary update, landing on
  /// this page if the reader comes back. Coming back re-reads the conversation.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _detailProvider.confirmSpeakerLabelingSession(conversationId: widget.conversation.id);
    } else if (state == AppLifecycleState.resumed) {
      // The list refresh on resume does not carry the transcript; re-read what is on screen.
      unawaited(_detailProvider.refreshConversation());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final summaryShownAt = _summaryShownAt;
    if (summaryShownAt != null && DateTime.now().difference(summaryShownAt) >= ValueMomentPaywall.summaryDwell) {
      ValueMomentPaywall.offer(PaywallMoment.ahaFirstSummary,
          conversation: _detailProvider.conversationOrNull ?? widget.conversation);
    }
    // Leaving mid-pass auto-confirms it: one summary update for the labels already saved.
    _detailProvider.leaveSpeakerLabelingSession(widget.conversation.id);
    unawaited(SiriIntegration.instance.setCurrentScreen("", null));
    _cancelOwnedTimers();
    _separation.dispose();
    _controller?.dispose();
    focusTitleField.dispose();
    focusOverviewField.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _recordingHeaderScroll.dispose();
    _ownedHealth?.dispose();
    _playbackController.dispose();
    _transcriptSelectTrigger.dispose();
    super.dispose();
  }

  /// Test seam for the cancel-completes-waiter contract. Production callers use [_delay].
  @visibleForTesting
  Future<void> ownedDelayForTesting(Duration duration) => _delay(duration);

  Future<void> _delay(Duration duration) {
    if (!mounted) return Future.value();
    final completer = Completer<void>();
    late final Timer timer;
    timer = Timer(duration, () {
      _ownedDelays.remove((timer, completer));
      if (!completer.isCompleted) completer.complete();
    });
    _ownedDelays.add((timer, completer));
    return completer.future;
  }

  void _cancelOwnedTimers() {
    for (final (timer, completer) in _ownedDelays) {
      timer.cancel();
      // Complete normally: `await _delay` sits in audio cleanup's try/finally.
      // An error would look like a download failure and arm another delay in catch.
      if (!completer.isCompleted) completer.complete();
    }
    _ownedDelays.clear();
  }

  /// Show the share to contacts bottom sheet
  void _showShareToContactsBottomSheet() {
    final provider = Provider.of<ConversationDetailProvider>(context, listen: false);
    showShareToContactsBottomSheet(context, provider.conversation);
  }

  String _getTabTitle(BuildContext context, ConversationTab tab) {
    switch (tab) {
      case ConversationTab.transcript:
        return context.l10n.transcriptTab;
      case ConversationTab.summary:
        return context.l10n.conversationTab;
      case ConversationTab.tasks:
        return context.l10n.tasks;
    }
  }

  Future<void> _maybePlayInitialSeek() async {
    if (_didInitialSeek || !mounted || _seekToSegmentCallback == null) return;
    var start = widget.initialSeekStart;
    var end = widget.initialSeekEnd;
    var segmentId = widget.initialSegmentId;
    var stopAtEnd = widget.stopAtInitialSeekEnd;
    if (start == null && widget.playRecordingStartMarker) {
      final conversation = _detailProvider.conversationOrNull;
      final origin = conversation?.startedAt;
      if (conversation == null || origin == null || !conversation.hasAudio()) return;
      final markerMs = (widget.recordingMarkerAt ?? conversation.occurredAt).difference(origin).inMilliseconds;
      final segment = conversation.transcriptSegments.where((segment) {
        return segment.start.isFinite &&
            segment.end.isFinite &&
            (segment.start * 1000).round() <= markerMs &&
            (segment.end * 1000).round() > markerMs;
      }).firstOrNull;
      if (segment == null) return;
      start = segment.start;
      end = segment.end;
      segmentId = segment.id;
      stopAtEnd = true;
    }
    if (start == null) return;
    _didInitialSeek = true;
    if (selectedTab != ConversationTab.transcript) {
      setState(() {
        selectedTab = ConversationTab.transcript;
      });
      _controller?.animateTo(_transcriptTabIndex);
    }
    try {
      await _seekToSegmentCallback!(start, end ?? start, stopAtEnd: stopAtEnd, segmentId: segmentId);
      if (mounted) HapticFeedback.lightImpact();
    } catch (_) {
      // Audio may be unavailable offline; search still opened the transcript tab.
    }
  }

  void _openRecordings(List<CaptureRecording> recordings) {
    showCaptureRecordingsSheet(
      context,
      recordings: recordings,
      controller: _separation,
      onOpen: _openRecording,
      onSeparate: _separateRecording,
    );
  }

  /// Opens another device's recording of this event: the loaded row when the
  /// list has it (even hidden behind the event's row), otherwise a fetch.
  Future<void> _openRecording(CaptureRecording recording) async {
    final list = context.read<ConversationProvider>();
    final target = await CaptureGroupPresentation.resolveMember(
      recording.id,
      loaded: list.conversations.followedBy(list.searchedConversations),
      fetch: getConversationById,
    );
    if (!mounted) return;
    if (target == null) {
      OmiFeedback.error(context, context.l10n.captureRecordingOpenFailed);
      return;
    }
    Navigator.pushReplacement(
      context,
      omiPageRoute(
        builder: (_) => ConversationDetailPage(
          conversation: target,
          isFromOnboarding: widget.isFromOnboarding,
          initialTab: selectedTab,
          health: widget.health,
        ),
      ),
    );
  }

  /// Separation is sticky on the server; afterwards the detail and the list
  /// reload so both show the new membership.
  Future<bool> _separateRecording(CaptureRecording recording) {
    trackConversationAction(ConversationActionAction.separate, ConversationActionSurface.detailBody);
    final detail = context.read<ConversationDetailProvider>();
    final list = context.read<ConversationProvider>();
    return _separation.separate(
      recording.id,
      reload: () async {
        await detail.refreshConversation();
        await (list.hasActiveSearch ? list.searchConversations(list.previousQuery) : list.forceRefreshConversations());
      },
    );
  }

  static const _overflowActions = {
    'copy_transcript': ConversationActionAction.copyTranscript,
    'copy_summary': ConversationActionAction.copySummary,
    'download_audio': ConversationActionAction.shareAudio,
    'test_prompt': ConversationActionAction.testPrompt,
    'reprocess': ConversationActionAction.reprocess,
    'link_event': ConversationActionAction.linkEvent,
    'copy_conversation_id': ConversationActionAction.copyConversationId,
    'rename': ConversationActionAction.rename,
    'move_to_folder': ConversationActionAction.moveFolder,
    'visibility': ConversationActionAction.visibility,
    'recordings': ConversationActionAction.recordingsOpen,
    'delete': ConversationActionAction.delete,
  };

  void _handleMenuSelection(BuildContext context, String value, ConversationDetailProvider provider) async {
    // Track the menu action selection
    PlatformManager.instance.analytics.conversationThreeDotsMenuActionSelected(
      conversationId: provider.conversation.id,
      action: value,
    );

    final tracked = _overflowActions[value];
    if (tracked != null) trackConversationAction(tracked, ConversationActionSurface.overflow);

    switch (value) {
      case 'copy_transcript':
        _copyContent(context, provider.conversation.getTranscript(generate: true), context.l10n.transcript);
        break;
      case 'copy_summary':
        // Copy the source the reader put on screen (a chip can show Omi while the canonical
        // selection is still a template's result), not the canonical selection.
        _copyContent(context, provider.getDisplayedSummarySelection().content, context.l10n.summary);
        break;
      case 'download_audio':
        await _downloadAudio(context, provider);
        break;
      case 'share_summary_card':
        _openShareCardStudio(context, provider);
        break;
      case 'test_prompt':
        routeToPage(context, TestPromptsPage(conversation: provider.conversation));
        break;
      case 'reprocess':
        if (provider.loadingReprocessConversation) break;
        if (!context.read<ConnectivityProvider>().isConnected) {
          ConnectivityProvider.showNoInternetDialog(context);
          break;
        }
        // The Summary tab is the single progress and (with the v2 gate) failure surface, so a
        // request started from the ⋯ menu while Transcript is open moves there.
        _openSummaryTab();
        await provider.reprocessConversation();
        break;
      case 'link_event':
        _handleLinkEvent(context, provider);
        break;
      case 'copy_conversation_id':
        _copyContent(context, provider.conversation.id, null);
        break;
      case 'rename':
        final controller = provider.titleController;
        provider.titleFocusNode?.requestFocus();
        if (controller != null) {
          controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length);
        }
        break;
      case 'move_to_folder':
        await showConversationFolderSheet(context, provider.conversation, source: 'detail_page_menu');
        break;
      case 'visibility':
        ConversationVisibilitySheet.show(context, provider.conversation);
        break;
      case 'recordings':
        final recordings = CaptureGroupPresentation.recordings(provider.conversation);
        if (recordings.isNotEmpty) _openRecordings(recordings);
        break;
      case 'delete':
        _handleDelete(context, provider);
        break;
    }
  }

  Future<void> _handleLinkEvent(BuildContext context, ConversationDetailProvider provider) async {
    final integrationProvider = Provider.of<IntegrationProvider>(context, listen: false);
    final isConnected = integrationProvider.hasLoaded
        ? integrationProvider.isAppConnected(IntegrationApp.googleCalendar)
        : SharedPreferencesUtil().getBool('google_calendar_connected');

    if (isConnected) {
      await showLinkEventSheet(context);
      return;
    }
    final connect = await showOmiConfirm(
      context,
      title: context.l10n.googleCalendarNotConnected,
      message: context.l10n.googleCalendarConnectPrompt,
      confirmLabel: context.l10n.connect,
    );
    if (connect && context.mounted) routeToPage(context, const IntegrationsPage());
  }

  /// One delete path with the list (D5): confirm unless opted out, close the page, then the list
  /// shows Undo while the provider holds the server delete back.
  Future<void> _handleDelete(BuildContext context, ConversationDetailProvider provider) async {
    HapticFeedback.mediumImpact();
    if (!await confirmConversationDelete(context) || !context.mounted) return;
    final conversation = provider.conversation;
    final listContext = Navigator.of(context).context;
    Navigator.pop(context, {'deleted': true}); // Close detail page
    unawaited(deleteConversationsWithUndo(listContext, [conversation]));
  }

  void _copyContent(BuildContext context, String content, String? what) {
    HapticFeedback.lightImpact();
    OmiClipboard.copy(context, content, what: what);
  }

  Future<void> _downloadAudio(BuildContext context, ConversationDetailProvider provider) async {
    if (!mounted) return;

    setState(() {
      _isDownloadingAudio = true;
    });

    final audioFileCount = provider.conversation.audioFiles.length;
    final startTime = DateTime.now();

    // Track share start
    PlatformManager.instance.analytics.audioShareStarted(
      conversationId: provider.conversation.id,
      audioFileCount: audioFileCount,
    );

    AudioDownloadService? service;
    // The sheet pops itself with its own context; Cancel, back and the scrim stop the download.
    final sheet = AudioDownloadSheetHandle.show(context, onCancel: () => service?.dispose());

    void showFailure() {
      if (!context.mounted) return;
      OmiFeedback.error(
        context,
        context.l10n.audioDownloadFailed,
        actionLabel: context.l10n.tryAgain,
        onAction: () => _downloadAudio(context, provider),
      );
    }

    try {
      service = AudioDownloadService();

      final file = await service.downloadAndCombineAudio(
        provider.conversation,
        onProgress: (progress) => sheet.progress.value = progress,
        onStageChange: (stage) {
          sheet.state.value = switch (stage) {
            AudioDownloadStage.preparing => AudioDownloadState.preparing,
            AudioDownloadStage.downloading => AudioDownloadState.downloading,
            AudioDownloadStage.processing => AudioDownloadState.processing,
          };
        },
      );
      if (sheet.cancelled) return;

      if (file != null) {
        sheet.state.value = AudioDownloadState.success;
        await _delay(const Duration(milliseconds: 500));
        sheet.close();
        if (sheet.cancelled) return;

        final mimeType = file.path.endsWith('.mp3') ? 'audio/mpeg' : 'audio/wav';
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: mimeType)],
            sharePositionOrigin: shareSheetOrigin(_shareButtonKey),
          ),
        );

        // Track successful completion
        final durationSeconds = DateTime.now().difference(startTime).inSeconds;
        PlatformManager.instance.analytics.audioShareCompleted(
          conversationId: provider.conversation.id,
          audioFileCount: audioFileCount,
          wasCombined: audioFileCount > 1,
          durationSeconds: durationSeconds,
        );

        await service.cleanup();
      } else {
        sheet.close();
        PlatformManager.instance.analytics.audioShareFailed(
          conversationId: provider.conversation.id,
          errorMessage: 'No audio files available',
        );
        showFailure();
      }
    } catch (e) {
      Logger.debug('Error downloading audio: $e');
      sheet.close();
      if (!sheet.cancelled) {
        PlatformManager.instance.analytics.audioShareFailed(
          conversationId: provider.conversation.id,
          errorMessage: e.toString(),
        );
        showFailure();
      }
    } finally {
      sheet.close();
      service?.dispose();
      if (mounted) {
        setState(() {
          _isDownloadingAudio = false;
        });
      }
    }
  }

  Future<void> _showSyncedWikiPagesSheet(List<WikiPageSummary> pages) async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String typeLabel(String pageType) => switch (pageType) {
          'methodology' => zh ? '方法论' : 'Playbook',
          'project' => zh ? '项目' : 'Project',
          'person' => zh ? '人物' : 'People',
          _ => zh ? '主题' : 'Topic',
        };
    final chosen = await showOmiSheet<WikiPageSummary>(
      context: context,
      title: zh ? '已同步 ${pages.length} 篇 Wiki 词条' : 'Synced ${pages.length} Wiki pages',
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65),
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: OmiSpacing.md),
            itemCount: pages.length,
            separatorBuilder: (_, __) => Divider(height: 1, thickness: 0.5, color: HmColors.divider),
            itemBuilder: (_, index) {
              final page = pages[index];
              return InkWell(
                key: ValueKey('synced_wiki_page_${page.id}'),
                onTap: () => Navigator.pop(sheetContext, page),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: HmColors.chipBg,
                              borderRadius: OmiRadius.pillAll,
                            ),
                            child: Text(
                              typeLabel(page.pageType),
                              style: HmType.caption.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: HmColors.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              page.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HmType.body.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, size: 18, color: HmColors.textTertiary),
                        ],
                      ),
                      if (page.summary.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          page.summary.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: HmType.caption.copyWith(color: HmColors.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    if (mounted && chosen != null) {
      await routeToPage(context, WikiPageDetailPage(pageId: chosen.id));
    }
  }

  Future<void> _writeWiki(ServerConversation conversation) async {
    if (_isWritingWiki) return;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    setState(() => _isWritingWiki = true);
    OmiFeedback.progress(context, zh ? '正在同步到 Wiki，请稍候…' : 'Syncing to Wiki…');
    try {
      final result = widget.syncConversationToWiki != null
          ? await widget.syncConversationToWiki!(conversation.id)
          : await WikiApi.syncConversation(conversation.id);
      if (!mounted) return;
      if (result.pages.isEmpty && result.errors.isNotEmpty) {
        OmiFeedback.error(context, zh ? '同步到 Wiki 失败，请重试' : 'Sync to Wiki failed. Try again.');
        return;
      }
      if (result.pages.isEmpty) {
        OmiFeedback.info(
          context,
          zh ? '这条录音暂无足够内容可同步到 Wiki' : 'Not enough content to sync to Wiki.',
        );
        return;
      }
      final confirmText = result.alreadyUpToDate
          ? (zh
              ? '本条录音内容已是最新，已关联 ${result.pages.length} 篇 Wiki 词条'
              : 'Already up to date (${result.pages.length} Wiki pages)')
          : result.compiledCount > 1
              ? (zh ? '已从本条录音沉淀 ${result.compiledCount} 篇 Wiki 词条' : 'Synced ${result.compiledCount} Wiki pages')
              : (zh ? '已同步到 Wiki' : 'Synced to Wiki');
      if (ModalRoute.of(context)?.isCurrent == true) {
        if (result.alreadyUpToDate) {
          OmiFeedback.info(context, confirmText);
        } else {
          OmiFeedback.confirm(context, confirmText);
        }
        if (result.pages.length == 1) {
          final single = result.pages.first;
          final initial = result.primaryPage?.id == single.id ? result.primaryPage : null;
          await routeToPage(context, WikiPageDetailPage(pageId: single.id, initialPage: initial));
        } else {
          await _showSyncedWikiPagesSheet(result.pages);
        }
      } else {
        OmiFeedback.confirm(
          context,
          zh ? '$confirmText，可在个人 Wiki 查看' : '$confirmText. View in Personal Wiki.',
        );
      }
    } on WikiApiException catch (err) {
      if (!mounted) return;
      if (err.statusCode == 404 && err.detail == 'no_wiki_evidence') {
        OmiFeedback.info(
          context,
          zh ? '这条录音暂无足够内容可同步到 Wiki' : 'Not enough content to sync to Wiki.',
        );
      } else {
        OmiFeedback.error(context, zh ? '同步到 Wiki 失败，请重试' : 'Sync to Wiki failed. Try again.');
      }
    } catch (_) {
      if (mounted) OmiFeedback.error(context, zh ? '同步到 Wiki 失败，请重试' : 'Sync to Wiki failed. Try again.');
    } finally {
      if (mounted) setState(() => _isWritingWiki = false);
    }
  }

  Future<void> _toggleStarred(ConversationDetailProvider provider) async {
    setState(() => _isTogglingStarred = true);
    HapticFeedback.mediumImpact();
    try {
      final newStarredState = !provider.conversation.starred;
      final success = await setConversationStarred(provider.conversation.id, newStarredState);
      if (!mounted) return;
      if (success) {
        provider.conversation.starred = newStarredState;
        context.read<ConversationProvider>().updateConversationInSortedList(provider.conversation);
        PlatformManager.instance.analytics.conversationStarToggled(
          conversation: provider.conversation,
          starred: newStarredState,
          source: 'detail_page_button',
        );
      } else {
        OmiFeedback.error(context, context.l10n.failedToUpdateStarred);
      }
    } catch (e) {
      Logger.debug('Failed to toggle starred status: $e');
      if (mounted) OmiFeedback.error(context, context.l10n.failedToUpdateStarred);
    } finally {
      if (mounted) setState(() => _isTogglingStarred = false);
    }
  }

  /// Shares the conversation's link. A private conversation is made public only after the reader
  /// agrees ("Anyone with the link can view"), and goes back to private if the share sheet reports
  /// that it was dismissed without sharing.
  Future<void> _shareConversation(ConversationDetailProvider provider) async {
    HapticFeedback.mediumImpact();
    final conversation = provider.conversation;
    final wasPrivate = conversation.visibility != ConversationVisibility.shared;
    if (wasPrivate) {
      final confirmed = await showOmiConfirm(
        context,
        title: context.l10n.shareConversationQuestion,
        message: context.l10n.anyoneWithLinkCanView,
        confirmLabel: context.l10n.share,
      );
      if (!confirmed || !mounted) return;
    }

    setState(() => _isSharing = true);
    try {
      if (wasPrivate) {
        final shared = await setConversationVisibility(conversation.id);
        if (!mounted) return;
        if (!shared) {
          OmiFeedback.error(context, context.l10n.conversationUrlNotShared);
          return;
        }
        provider.updateVisibilityLocally(ConversationVisibility.shared);
      }
      final origin = shareSheetOrigin(_shareButtonKey);
      // The sheet is up once the call is made; the button stops spinning while it is shown.
      final result = shareConversationLink(conversation, sharePositionOrigin: origin);
      await _delay(const Duration(milliseconds: 150));
      if (mounted) setState(() => _isSharing = false);
      final outcome = await result;
      if (wasPrivate && outcome.status == ShareResultStatus.dismissed) {
        final reverted = await setConversationVisibility(
          conversation.id,
          visibility: ConversationVisibility.private_.value,
        );
        if (reverted && mounted) provider.updateVisibilityLocally(ConversationVisibility.private_);
      }
    } catch (e) {
      Logger.debug('Failed to share conversation: $e');
      if (mounted) OmiFeedback.error(context, context.l10n.conversationUrlNotShared);
    } finally {
      if (mounted && _isSharing) setState(() => _isSharing = false);
    }
  }

  (String guestName, String giverName) _inferGuestAndGiverNames(BuildContext context, ServerConversation conversation) {
    final giverName = SharedPreferencesUtil().givenName.trim();
    final people = context.read<PeopleProvider?>()?.people ?? SharedPreferencesUtil().cachedPeople;
    final peopleById = {for (final p in people) p.id: p.name.trim()};
    final charsByPerson = <String, int>{};
    for (final seg in conversation.transcriptSegments) {
      if (seg.isUser) continue;
      final pid = seg.personId;
      if (pid == null || pid.isEmpty) continue;
      final name = peopleById[pid] ?? '';
      if (name.isEmpty) continue;
      charsByPerson[name] = (charsByPerson[name] ?? 0) + seg.text.trim().length;
    }
    var bestName = '';
    var bestCount = 0;
    charsByPerson.forEach((name, count) {
      if (count > bestCount) {
        bestCount = count;
        bestName = name;
      }
    });
    return (bestName, giverName);
  }

  List<GiftCardSpeakerOption> _collectSpeakerOptions(BuildContext context, ServerConversation conversation) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final people = context.read<PeopleProvider?>()?.people ?? SharedPreferencesUtil().cachedPeople;
    final peopleById = {for (final p in people) p.id: p.name.trim()};
    final giverName = SharedPreferencesUtil().givenName.trim();
    final chapters = widget.es100Chapters.length > 1
        ? [for (final ch in widget.es100Chapters) ch.id == conversation.id ? conversation : ch]
        : [conversation];

    final summaryMarkdowns = <String>[];
    final seenContents = <String>{};
    void addMarkdown(String content) {
      final trimmed = content.trim();
      if (trimmed.isNotEmpty && seenContents.add(trimmed)) {
        summaryMarkdowns.add(trimmed);
      }
    }

    const priorityTemplates = {'omi-summary-panel-forum', kGuestQuoteTemplateId};
    for (final ch in chapters) {
      for (final r in ch.appResults) {
        if (priorityTemplates.contains(r.appId)) addMarkdown(r.content);
      }
    }
    for (final ch in chapters) {
      for (final r in ch.appResults) {
        if (!priorityTemplates.contains(r.appId)) addMarkdown(r.content);
      }
    }
    addMarkdown(conversation.structured.overview);

    final segments = [
      for (final ch in chapters)
        for (final seg in ch.transcriptSegments)
          (text: seg.text, speakerId: seg.speakerId, personId: seg.personId, isUser: seg.isUser),
    ];

    return extractGiftCardSpeakerOptions(
      segments: segments,
      summaryMarkdowns: summaryMarkdowns,
      peopleById: peopleById,
      ownerName: giverName,
      zh: zh,
    );
  }

  void _openShareCardStudio(
    BuildContext context,
    ConversationDetailProvider provider, {
    ShareCardLayout? forcedLayout,
    String? overrideContent,
    String? overrideTemplateId,
    VoidCallback? onRegenerateWithMember,
  }) {
    final conversation = provider.conversation;
    final selection = provider.getDisplayedSummarySelection();
    final markdown = (overrideContent ?? selection.content).trim();
    if (markdown.isEmpty) {
      OmiFeedback.error(context, context.l10n.somethingWentWrongTryAgain);
      return;
    }
    final templateId = overrideTemplateId ?? selection.appId;
    final (guestName, giverName) = _inferGuestAndGiverNames(context, conversation);
    final dateText = OmiDateFormat.of(context).dateTime(conversation.occurredAt.toLocal());
    final rawAddress = conversation.geolocation?.address?.trim() ?? '';
    final locationText = rawAddress.length > 18 ? rawAddress.split(',').first.trim() : rawAddress;
    final cardContent = ShareCardContent.fromMarkdown(
      conversationTitle: conversation.structured.title,
      markdown: markdown,
      templateId: templateId,
      defaultGuestName: guestName,
      dateText: dateText,
      locationText: locationText,
      giverName: giverName,
    );
    routeToPage(
      context,
      ShareCardStudioPage(
        content: cardContent,
        initialLayout: forcedLayout,
        onRegenerateWithMember: onRegenerateWithMember,
      ),
    );
  }

  Future<void> _handleGuestGiftCardShare(BuildContext context, ConversationDetailProvider provider) async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final existing = provider.conversation.appResults
        .where((r) => r.appId == kGuestQuoteTemplateId && r.content.trim().isNotEmpty)
        .firstOrNull;
    final speakers = _collectSpeakerOptions(context, provider.conversation);
    final config = await showGiftCardOptionsSheet(
      context,
      speakers: speakers,
      hasExistingCard: existing != null,
    );
    if (!mounted || config == null) return;

    void reopenPicker() {
      if (mounted) {
        unawaited(_handleGuestGiftCardShare(this.context, provider));
      }
    }

    if (config.openExisting && existing != null) {
      _openShareCardStudio(
        this.context,
        provider,
        forcedLayout: ShareCardLayout.giftQuote,
        overrideContent: existing.content,
        overrideTemplateId: kGuestQuoteTemplateId,
        onRegenerateWithMember: reopenPicker,
      );
      return;
    }
    if (!this.context.read<ConnectivityProvider>().isConnected) {
      ConnectivityProvider.showNoInternetDialog(this.context);
      return;
    }
    if (provider.loadingReprocessConversation) return;

    var dialogOpen = true;
    final targetLabel = config.targetSpeaker == '__all__'
        ? (zh ? '全场嘉宾' : 'all speakers')
        : (config.targetSpeaker?.split('（').first.trim() ?? (zh ? '嘉宾' : 'guest'));
    showDialog<void>(
      context: this.context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: HmColors.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          content: Row(
            children: [
              const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  zh ? '正在为「$targetLabel」提炼金句卡...' : 'Crafting quote card for $targetLabel...',
                  style: TextStyle(fontSize: 14.5, color: HmColors.text),
                ),
              ),
            ],
          ),
        ),
      ),
    ).then((_) => dialogOpen = false);

    final scope = widget.es100Chapters.length > 1 ? 'recording' : null;
    final ok = await provider.reprocessConversation(
      appId: kGuestQuoteTemplateId,
      scope: scope,
      targetSpeaker: config.targetSpeaker,
      depth: config.depth,
    );
    if (!mounted) return;
    if (dialogOpen) {
      Navigator.of(this.context, rootNavigator: true).pop();
    }
    final generated = provider.conversation.appResults
        .where((r) => r.appId == kGuestQuoteTemplateId && r.content.trim().isNotEmpty)
        .firstOrNull;
    if (ok && generated != null) {
      _openShareCardStudio(
        this.context,
        provider,
        forcedLayout: config.depth == 'detailed' ? ShareCardLayout.carousel : ShareCardLayout.giftQuote,
        overrideContent: generated.content,
        overrideTemplateId: kGuestQuoteTemplateId,
        onRegenerateWithMember: reopenPicker,
      );
    } else {
      OmiFeedback.error(this.context, zh ? '暂时无法生成金句卡，请稍后再试' : this.context.l10n.somethingWentWrongTryAgain);
    }
  }

  Future<void> _showUnifiedShareSheet(BuildContext context, ConversationDetailProvider provider) async {
    final l10n = context.l10n;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final conversation = provider.conversation;
    final summary = provider.getDisplayedSummarySelection().content.trim();
    final hasAudio = conversation.hasAudio();
    final hasTranscript = conversation.transcriptSegments.isNotEmpty;
    final metadataText = OmiDateFormat.of(context).dateTime(conversation.occurredAt.toLocal());
    final visibilityLabel = conversation.visibility == ConversationVisibility.private_ ? l10n.private : l10n.shared;

    void runAfterSheetDismiss(VoidCallback action) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 240)).then((_) {
        if (mounted) action();
      }));
    }

    final primaryTiles = <ConversationShareTile>[
      if (hasTranscript)
        ConversationShareTile(
          title: zh ? '伴手礼金句卡' : 'Gift quote card',
          subtitle: zh ? '送给对面嘉宾' : 'For your guest',
          icon: Icons.card_giftcard_rounded,
          accentColor: const Color(0xFFEA580C),
          onTap: () => runAfterSheetDismiss(() => _handleGuestGiftCardShare(context, provider)),
        ),
      if (summary.isNotEmpty)
        ConversationShareTile(
          title: zh ? '纪要卡片' : 'Summary card',
          subtitle: zh ? '多款样式 / 长图' : 'Themes & long card',
          icon: Icons.auto_awesome_mosaic_outlined,
          accentColor: HmColors.methodologyInk,
          onTap: () => runAfterSheetDismiss(() => _handleMenuSelection(context, 'share_summary_card', provider)),
        ),
      ConversationShareTile(
        title: zh ? '分享链接' : 'Share link',
        subtitle: zh ? '公开访问' : 'Public link',
        icon: Icons.link_rounded,
        accentColor: HmColors.primary,
        onTap: () => runAfterSheetDismiss(() {
          trackConversationAction(ConversationActionAction.share, ConversationActionSurface.topBar);
          unawaited(_shareConversation(provider));
        }),
      ),
      if (hasAudio)
        ConversationShareTile(
          title: l10n.shareAudio,
          subtitle: zh ? '原始录音' : 'Audio file',
          icon: Icons.graphic_eq_rounded,
          accentColor: HmColors.recordingPeak,
          onTap: _isDownloadingAudio
              ? null
              : () => runAfterSheetDismiss(() => _handleMenuSelection(context, 'download_audio', provider)),
        ),
    ];

    final secondaryRows = <ConversationShareRow>[
      if (summary.isNotEmpty)
        ConversationShareRow(
          title: l10n.copySummary,
          icon: Icons.content_copy_rounded,
          onTap: () => _handleMenuSelection(context, 'copy_summary', provider),
        ),
      if (conversation.transcriptSegments.isNotEmpty)
        ConversationShareRow(
          title: l10n.copyTranscript,
          icon: Icons.subject_rounded,
          onTap: () => _handleMenuSelection(context, 'copy_transcript', provider),
        ),
    ];

    final selected = await showConversationShareSheet(
      context: context,
      title: l10n.share,
      conversationTitle: conversation.structured.title,
      metadataText: metadataText,
      visibilityLabel: visibilityLabel,
      primaryTiles: primaryTiles,
      secondaryRows: secondaryRows,
    );
    if (mounted && selected != null) {
      selected();
    }
  }

  Future<void> _showConversationActionsSheet(BuildContext context, ConversationDetailProvider provider) async {
    final l10n = context.l10n;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final showDeveloperTools = conversationDetailShowsDeveloperTools();
    final conversation = provider.conversation;
    final starred = conversation.starred;
    final hasRecordings = CaptureGroupPresentation.recordings(conversation).isNotEmpty;
    final summarySelection = provider.getSummarySelection();
    final summaryApp =
        summarySelection.isApp ? provider.appsList.where((app) => app.id == summarySelection.appId).firstOrNull : null;

    void handleSearch() {
      trackConversationAction(ConversationActionAction.search, ConversationActionSurface.overflow);
      if (_isSearching) {
        _closeSearch();
      } else {
        if (selectedTab == ConversationTab.tasks) _openSummaryTab();
        setState(() => _isSearching = true);
        _searchFocusNode.requestFocus();
        PlatformManager.instance.analytics.conversationDetailSearchClicked(
          conversationId: provider.conversation.id,
        );
      }
      HapticFeedback.mediumImpact();
    }

    final primaryActions = <ConversationActionItem>[
      if (ios)
        ConversationActionItem(
          title: starred ? (zh ? '取消收藏' : l10n.unstarConversation) : (zh ? '收藏对话' : l10n.starConversation),
          icon: Icon(
            starred ? Icons.star_rounded : Icons.star_outline_rounded,
            size: 19,
            color: starred ? HmColors.recordingHeartTrace : HmColors.text,
          ),
          onTap: _isTogglingStarred
              ? null
              : () {
                  trackConversationAction(
                    starred ? ConversationActionAction.unstar : ConversationActionAction.star,
                    ConversationActionSurface.overflow,
                  );
                  _toggleStarred(provider);
                },
        ),
      if (!ios && !conversation.discarded)
        ConversationActionItem(
          title: l10n.summaryTemplate,
          subtitle: summarySelection.isApp ? (summaryApp?.name ?? l10n.unknownApp) : null,
          icon: const FaIcon(FontAwesomeIcons.wandMagicSparkles, size: 15),
          onTap: () {
            PlatformManager.instance.analytics.conversationThreeDotsMenuActionSelected(
              conversationId: conversation.id,
              action: 'summary_template',
            );
            showSummarizedAppsSheet(context, es100Chapters: widget.es100Chapters);
          },
        ),
      if (ios)
        ConversationActionItem(
          title: l10n.search,
          icon: const Icon(Icons.search_rounded, size: 19),
          onTap: handleSearch,
        ),
      if (!conversation.discarded)
        ConversationActionItem(
          title: l10n.reprocessConversation,
          icon: const FaIcon(FontAwesomeIcons.arrowsRotate, size: 15),
          onTap:
              provider.loadingReprocessConversation ? null : () => _handleMenuSelection(context, 'reprocess', provider),
        ),
      if (!ios)
        ConversationActionItem(
          title: l10n.search,
          icon: const FaIcon(FontAwesomeIcons.magnifyingGlass, size: 15),
          onTap: handleSearch,
        ),
      if (!conversation.discarded)
        ConversationActionItem(
          title: l10n.renameConversation,
          icon: const FaIcon(FontAwesomeIcons.pen, size: 15),
          onTap: () => _handleMenuSelection(context, 'rename', provider),
        ),
      ConversationActionItem(
        title: l10n.moveToFolder,
        icon: const FaIcon(FontAwesomeIcons.folder, size: 15),
        onTap: () => _handleMenuSelection(context, 'move_to_folder', provider),
      ),
      ConversationActionItem(
        title: l10n.visibility,
        trailingText: conversation.visibility == ConversationVisibility.private_ ? l10n.private : l10n.shared,
        icon: FaIcon(
          conversation.visibility == ConversationVisibility.private_ ? FontAwesomeIcons.lock : FontAwesomeIcons.globe,
          size: 15,
        ),
        onTap: () => _handleMenuSelection(context, 'visibility', provider),
      ),
    ];

    final moreActions = <ConversationActionItem>[
      if (!ios) ...[
        ConversationActionItem(
          title: l10n.copySummary,
          icon: const FaIcon(FontAwesomeIcons.clone, size: 15),
          onTap: () => _handleMenuSelection(context, 'copy_summary', provider),
        ),
        ConversationActionItem(
          title: l10n.copyTranscript,
          icon: const FaIcon(FontAwesomeIcons.copy, size: 15),
          onTap: () => _handleMenuSelection(context, 'copy_transcript', provider),
        ),
        if (conversation.hasAudio())
          ConversationActionItem(
            title: l10n.shareAudio,
            icon: const FaIcon(FontAwesomeIcons.share, size: 15),
            onTap: _isDownloadingAudio ? null : () => _handleMenuSelection(context, 'download_audio', provider),
          ),
      ],
      if (conversation.calendarEvent == null)
        ConversationActionItem(
          title: l10n.linkEvent,
          icon: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(4)),
            child: Image.asset('assets/integration_app_logos/google-calendar.png', width: 17, height: 17),
          ),
          onTap: () => _handleMenuSelection(context, 'link_event', provider),
        ),
      if (ios &&
          !conversation.discarded &&
          !conversation.isLocked &&
          conversation.status == ConversationStatus.completed &&
          !provider.isReprocessingOpenConversation &&
          summarySelection.content.trim().isNotEmpty)
        ConversationActionItem(
          title: zh ? '用此模版去工坊创作' : 'Create in Workshop',
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          onTap: () {
            final selection = provider.getDisplayedSummarySelection();
            openWorkshopAnalysis(context, conversation.id, selection.sourceKey, selection.content);
          },
        ),
      if (ios &&
          !conversation.discarded &&
          !conversation.isLocked &&
          conversation.status == ConversationStatus.completed &&
          conversation.structured.title.trim().isNotEmpty)
        ConversationActionItem(
          key: const Key('conversation_action_sync_wiki'),
          title: _isWritingWiki ? (zh ? '正在同步到 Wiki…' : 'Syncing to Wiki…') : (zh ? '同步到 Wiki' : 'Sync to Wiki'),
          trailingText: _isWritingWiki ? (zh ? '进行中' : 'In progress') : null,
          icon: _isWritingWiki
              ? const OmiSpinner(size: OmiSpinnerSize.small)
              : const Icon(Icons.menu_book_outlined, size: 18),
          onTap: _isWritingWiki ? null : () => unawaited(_writeWiki(conversation)),
        ),
      if (!conversation.discarded &&
          KnowledgeGraphApi.usesRecordingGraph &&
          conversation.status == ConversationStatus.completed &&
          !conversation.isLocked &&
          conversation.transcriptSegments.any((segment) => segment.text.trim().isNotEmpty))
        ConversationActionItem(
          title: zh ? '本条录音图谱' : 'Recording graph',
          icon: const Icon(Icons.hub_outlined, size: 18),
          onTap: () => showConversationGraphStatus(context, conversation.id),
        ),
      // A locked conversation is refused to connectors until it is unlocked, so it is not offered.
      if (!conversation.discarded && !conversation.isLocked)
        ConversationActionItem(
          title: l10n.askAboutConversation,
          icon: const FaIcon(FontAwesomeIcons.message, size: 15),
          onTap: () {
            PlatformManager.instance.analytics.conversationThreeDotsMenuActionSelected(
              conversationId: conversation.id,
              action: 'ask_agent',
            );
            showAskAgentSheet(context, conversation);
          },
        ),
      if (ios && !conversation.isLocked && !conversation.discarded && conversation.transcriptSegments.isNotEmpty)
        ConversationActionItem(
          title: l10n.selectOption,
          icon: const Icon(Icons.checklist_rounded, size: 18),
          onTap: () {
            if (selectedTab != ConversationTab.transcript) {
              _openTranscriptTab();
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _transcriptSelectTrigger.value++;
            });
          },
        ),
      if (hasRecordings)
        ConversationActionItem(
          title: l10n.recordings,
          icon: const FaIcon(FontAwesomeIcons.layerGroup, size: 15),
          onTap: () => _handleMenuSelection(context, 'recordings', provider),
        ),
      if (showDeveloperTools) ...[
        ConversationActionItem(
          title: l10n.copyConversationId,
          icon: const FaIcon(FontAwesomeIcons.clipboard, size: 15),
          onTap: () => _handleMenuSelection(context, 'copy_conversation_id', provider),
        ),
        ConversationActionItem(
          title: l10n.testPrompt,
          icon: const FaIcon(FontAwesomeIcons.commentDots, size: 15),
          onTap: () => _handleMenuSelection(context, 'test_prompt', provider),
        ),
      ],
    ];

    final destructiveAction = ConversationActionItem(
      title: l10n.delete,
      destructive: true,
      icon: const FaIcon(FontAwesomeIcons.trashCan, size: 15, color: HmColors.danger),
      onTap: () => _handleMenuSelection(context, 'delete', provider),
    );

    final selected = await showConversationDetailActionsSheet(
      context: context,
      primaryActions: primaryActions,
      moreActions: moreActions,
      moreLabel: zh ? '更多功能' : 'More',
      destructiveAction: destructiveAction,
    );
    if (mounted && selected != null) {
      selected();
    }
  }

  /// Ask about this conversation (#4515), from the bottom bar's Ask button or Ask Omi bar. Chat is a
  /// pushed page (D1).
  void _openAskOmi(ConversationDetailProvider provider) {
    trackConversationAction(ConversationActionAction.askOmi, ConversationActionSurface.detailBody);
    final convo = provider.conversation;
    final selectedId = selectedTab == ConversationTab.transcript ? _playbackController.currentSegmentId : null;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    openChatSheet(
      context,
      ChatPage(
        initialDraft: selectedId == null ? null : (zh ? '请解释这段录音' : 'Explain this recording excerpt'),
        initialChatContext: ChatPageContext(
          type: 'conversation',
          id: convo.id,
          title: convo.structured.title,
          segmentIds: selectedId == null ? const [] : [selectedId],
        ),
      ),
    );
  }

  void _switchEs100Chapter(ServerConversation current, ServerConversation target) {
    if (target.id == current.id) return;
    final members = widget.es100Chapters.isEmpty ? [current] : widget.es100Chapters;
    Navigator.pushReplacement(
      context,
      omiInPlacePageRoute(
        builder: (_) => ConversationDetailPage(
          conversation: target,
          initialTab: selectedTab,
          health: widget.health,
          es100Chapters: members,
        ),
      ),
    );
  }

  Future<void> _openEs100Chapters(ServerConversation conversation) async {
    final members = widget.es100Chapters.isEmpty ? [conversation] : widget.es100Chapters;
    final chapters = <({ServerConversation member, double start, String title, bool isMemberLead})>[];
    for (final original in members) {
      final member = original.id == conversation.id ? conversation : original;
      final memberTitle = member.structured.title.trim();
      final segments = member.transcriptSegments;
      if (segments.isEmpty) {
        chapters.add((member: member, start: 0, title: memberTitle, isMemberLead: true));
        continue;
      }
      final ordered = [...segments]..sort((a, b) => a.start.compareTo(b.start));
      double? lastEnd;
      var addedForMember = false;
      for (final segment in ordered) {
        if (segment.text.trim().isEmpty || segment.start < 0 || segment.end < segment.start) continue;
        if (lastEnd == null || segment.start - lastEnd >= 120) {
          final title = !addedForMember && memberTitle.isNotEmpty ? memberTitle : segment.text.trim();
          chapters.add((member: member, start: segment.start, title: title, isMemberLead: !addedForMember));
          addedForMember = true;
        }
        if (lastEnd == null || segment.end > lastEnd) lastEnd = segment.end;
      }
      if (lastEnd == null) {
        chapters.add((member: member, start: 0, title: memberTitle, isMemberLead: true));
      }
    }
    final selection = await showOmiSheet<int>(
      context: context,
      title: context.l10n.recordingDetails,
      builder: (sheetContext) => ListView.builder(
        shrinkWrap: true,
        itemCount: chapters.length,
        itemBuilder: (_, index) {
          final chapter = chapters[index];
          final origin = chapter.member.startedAt ?? chapter.member.occurredAt;
          final time = origin.add(Duration(milliseconds: (chapter.start * 1000).round()));
          final timeText = OmiDateFormat.of(sheetContext).time(time.toLocal());
          final seconds = chapter.isMemberLead ? chapter.member.getDurationInSeconds() : 0;
          final durationText = seconds > 0 ? OmiDuration.compact(seconds, sheetContext.l10n) : '';
          final subtitle = durationText.isNotEmpty ? '$timeText · $durationText' : timeText;
          final isCurrent = chapter.isMemberLead && chapter.member.id == conversation.id;
          return HmRow(
            title: chapter.title,
            subtitle: subtitle,
            icon: isCurrent ? Icons.check_circle_rounded : null,
            color: isCurrent ? HmColors.accent : null,
            onTap: () => Navigator.pop(sheetContext, index),
          );
        },
      ),
    );
    if (!mounted || selection == null) return;
    final chapter = chapters[selection];
    if (chapter.member.id == conversation.id) {
      _openTranscriptTab();
      final play = _seekToSegmentCallback;
      if (play != null) {
        await play(chapter.start, chapter.start);
      } else {
        OmiFeedback.info(context, context.l10n.playbackAudioUnavailable);
      }
      return;
    }
    Navigator.pushReplacement(
      context,
      omiInPlacePageRoute(
        builder: (_) => ConversationDetailPage(
          conversation: chapter.member,
          initialTab: ConversationTab.transcript,
          initialSeekStart: chapter.start,
          health: widget.health,
          es100Chapters: members,
        ),
      ),
    );
  }

  Widget _buildHeaderActions(BuildContext context, ConversationDetailProvider provider) {
    final l10n = context.l10n;
    final starred = provider.conversation.starred;
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    Widget headerBtn({
      Key? key,
      required Widget icon,
      required String label,
      Color? color,
      VoidCallback? onPressed,
    }) =>
        ios
            ? HmGlassIconButton(
                key: key,
                icon: icon,
                label: label,
                color: color ?? HmColors.text,
                onPressed: onPressed,
              )
            : OmiIconButton.filled(key: key, icon: icon, label: label, color: color, onPressed: onPressed);
    return Padding(
      padding: const EdgeInsets.only(right: OmiSpacing.xxs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!provider.conversation.isLocked &&
              provider.conversation.source == ConversationSource.es100 &&
              (widget.es100Chapters.length > 1 || provider.conversation.transcriptSegments.any((s) => s.start >= 120)))
            headerBtn(
                icon: const Icon(Icons.view_list_rounded),
                label: l10n.recordingDetails,
                onPressed: () => _openEs100Chapters(provider.conversation)),
          if (!ios)
            headerBtn(
              key: const Key('conversation_star'),
              icon: _isTogglingStarred
                  ? const OmiSpinner(size: OmiSpinnerSize.small)
                  : FaIcon(starred ? FontAwesomeIcons.solidStar : FontAwesomeIcons.star, size: 16),
              label: starred ? l10n.unstarConversation : l10n.starConversation,
              color: starred ? Colors.amber : null,
              onPressed: _isTogglingStarred
                  ? null
                  : () {
                      trackConversationAction(
                        starred ? ConversationActionAction.unstar : ConversationActionAction.star,
                        ConversationActionSurface.topBar,
                      );
                      _toggleStarred(provider);
                    },
            ),
          // Share button sits cleanly beside overflow menu (unified sheet on iOS).
          KeyedSubtree(
            key: _shareButtonKey,
            child: headerBtn(
              key: const Key('conversation_share'),
              icon: _isSharing
                  ? const OmiSpinner(size: OmiSpinnerSize.small)
                  : ios
                      ? const Icon(Icons.ios_share_rounded, size: 18)
                      : const FaIcon(FontAwesomeIcons.arrowUpFromBracket, size: 16),
              label: l10n.share,
              onPressed: _isSharing
                  ? null
                  : () {
                      if (ios) {
                        unawaited(_showUnifiedShareSheet(context, provider));
                      } else {
                        trackConversationAction(ConversationActionAction.share, ConversationActionSurface.topBar);
                        _shareConversation(provider);
                      }
                    },
            ),
          ),
          headerBtn(
            key: const Key('conversation_more'),
            icon: ios
                ? const Icon(Icons.more_horiz_rounded, size: 19)
                : const FaIcon(FontAwesomeIcons.ellipsisVertical, size: 16),
            label: l10n.moreOptions,
            onPressed: () {
              HapticFeedback.mediumImpact();
              PlatformManager.instance.analytics.conversationThreeDotsMenuOpened(
                conversationId: provider.conversation.id,
              );
              unawaited(_showConversationActionsSheet(context, provider));
            },
          ),
        ],
      ),
    );
  }

  void _onSearchChanged(String value) {
    setState(() {
      _searchQuery = value;
      _updateSearchResults();
      if (value.isNotEmpty) {
        final provider = Provider.of<ConversationDetailProvider>(context, listen: false);
        PlatformManager.instance.analytics.conversationDetailSearchQueryEntered(
          conversationId: provider.conversation.id,
          query: value,
          resultsCount: _totalSearchResults,
          activeTab: _getTabTitle(context, selectedTab),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final health = _recordingHealth;
    if (health == null) return _buildDetail(context);
    return ListenableBuilder(listenable: health, builder: (context, _) => _buildDetail(context));
  }

  Widget _recordingHeartStatus(
    BuildContext context,
    Es100HealthController health,
    Map<DateTime, DateTime> windows,
  ) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final days = windows.keys;
    final busy = days.any((day) => switch (health.errorFor(day)) {
          PlatformException(code: 'es100_busy') => true,
          _ => false,
        });
    final failed = days.any((day) =>
        health.errorFor(day) != null ||
        (health.recordFor(day)?.data.errors.containsKey(Es100HealthMetric.heart) ?? false));
    final reading = windows.entries
        .any((entry) => health.loadingFor(entry.key) || health.needsDay(entry.key, through: entry.value));
    final String message;
    if (days.isEmpty) {
      message = zh ? '这段录音超出手环健康历史的读取范围。' : 'This recording is outside the band’s health history.';
    } else if (!health.connected) {
      message = zh ? '连接手环后可读取这段录音的心率。' : 'Connect the band to read heart rate for this recording.';
    } else if (reading) {
      message = zh ? '正在读取录音时段的心率…' : 'Reading heart rate for this recording…';
    } else if (busy) {
      message = zh ? '手环忙，录音结束后会重试读取。' : 'The band is busy. The app will retry when recording stops.';
    } else if (failed) {
      message = zh ? '心率同步失败。' : 'Could not sync heart rate.';
    } else {
      message = zh ? '手环未返回这段录音时段的心率采样。' : 'The band returned no heart-rate samples for this recording.';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 10.5, color: HmColors.textTertiary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (days.isNotEmpty && health.connected && !reading)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Future.wait(days.map(health.refreshDay)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  context.l10n.tryAgain,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDetail(BuildContext context) {
    // Empty shell on first build (before initState's setCachedConversation
    // post-frame); after init, an unresolved conversation pops the route.
    final detailProvider = context.watch<ConversationDetailProvider>();
    final conversation = detailProvider.conversationOrNull;
    if (conversation == null) {
      if (_providerInitialized) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        });
      }
      return const Scaffold();
    }

    // The bottom bar (and its backdrop) shows once there is something to play or ask about.
    final hasBar = conversation.transcriptSegments.isNotEmpty ||
        conversation.photos.isNotEmpty ||
        conversation.externalIntegration != null;
    final health = _recordingHealth;
    final window = conversation.isLocked ? null : Es100HealthController.recordingWindow(conversation);
    final readWindows = <DateTime, DateTime>{};
    if (health != null && window != null) {
      final today = DateUtils.dateOnly(DateTime.now());
      final earliest = DateTime(today.year, today.month, today.day - 7);
      var date = DateUtils.dateOnly(window.start);
      if (date.isBefore(earliest)) date = earliest;
      for (; date.isBefore(window.end) && !date.isAfter(today); date = DateTime(date.year, date.month, date.day + 1)) {
        final midnight = DateTime(date.year, date.month, date.day + 1);
        readWindows[date] = midnight.isBefore(window.end) ? midnight : window.end;
      }
      if (readWindows.entries.any((entry) => health.needsDay(entry.key, through: entry.value))) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          for (final entry in readWindows.entries) {
            health.ensureDay(entry.key, through: entry.value);
          }
        });
      }
    }
    final heart = health?.samplesDuring(conversation, Es100HealthMetric.heart) ?? const <Es100HealthSample>[];
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final inlinePlayer = ios && !conversation.isLocked && conversation.hasAudio();
    if (widget.playRecordingStartMarker && !_didInitialSeek && conversation.transcriptSegments.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybePlayInitialSeek());
    }
    void seekReady(ConversationSegmentPlayer seekFunction) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _seekToSegmentCallback = seekFunction);
        _maybePlayInitialSeek();
      });
    }

    void onAudioInteraction() {
      if (mounted && !_reviewInterrupted) setState(() => _reviewInterrupted = true);
    }

    final title = ConversationDetailHeader(
      onOpenRecordings: _openRecordings,
      es100Chapters: widget.es100Chapters,
      onOpenEs100Chapters: widget.es100Chapters.length > 1
          ? () => _openEs100Chapters(detailProvider.conversation)
          : null,
      onSelectEs100Chapter: widget.es100Chapters.length > 1
          ? (chapter) => _switchEs100Chapter(detailProvider.conversation, chapter)
          : null,
    );
    Future<void> openSource(String id) async {
      final segments = detailProvider.conversation.transcriptSegments;
      final segment = segments.where((segment) => segment.id == id).firstOrNull;
      if (segment == null) return;
      _playbackController.updateSegments(segments);
      final play = _seekToSegmentCallback;
      if (ios && play != null) {
        await play(segment.start, segment.end, stopAtEnd: true, segmentId: segment.id);
      } else {
        _openTranscriptTab();
        _playbackController.seek(segment.start, strict: true, segmentId: segment.id);
      }
    }

    // The transcript has its own playback-following list, so it cannot scroll
    // the outer header itself. Reveal it once per entry, including deep links.
    final transcriptActive = ios && selectedTab == ConversationTab.transcript;
    if (transcriptActive && !_transcriptWasActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showTranscriptContent());
    }
    _transcriptWasActive = transcriptActive;
    final tabs = ConversationDetailTabs(
      controller: _controller!,
      onTap: (index) {
        _hasExplicitTabSelection = true;
        if (index == _transcriptTabIndex && _transcriptWasActive) _showTranscriptContent();
      },
      segmented: ios,
      showTranscript: true,
      showTasks: false,
    );
    final inlinePlayerWidget = inlinePlayer
        ? ConversationBottomBar(
            key: ValueKey(('recording-player', conversation.id)),
            mode: ConversationBottomBarMode.recordingDetailPlayer,
            selectedTab: selectedTab,
            conversation: conversation,
            heart: heart,
            heartStatus: health == null || heart.isNotEmpty || window == null
                ? null
                : _recordingHeartStatus(context, health, readWindows),
            playbackController: _playbackController,
            onAudioInteraction: onAudioInteraction,
            onSeekFunctionReady: seekReady,
          )
        : null;

    final detail = MessageListener<ConversationDetailProvider>(
      showError: (error) {
        switch (error) {
          case 'REPROCESS_FAILED':
            // The redesigned Summary tab explains the failure in place, with its own actions.
            if (SummaryGenerationV2Gate.isEnabled) break;
            // The provider is shared: a reprocess started on another conversation can fail after
            // the reader opened this one. Report only this page's own failure, and retry only it.
            final failedId = detailProvider.lastFailedReprocessConversationId;
            if (failedId == null || failedId != detailProvider.conversationOrNull?.id) break;
            final appId = detailProvider.lastFailedReprocessAppId;
            final scope = detailProvider.lastFailedReprocessScope;
            OmiFeedback.error(
              context,
              context.l10n.errorProcessingConversation,
              actionLabel: context.l10n.tryAgain,
              onAction: () {
                if (detailProvider.conversationOrNull?.id == failedId) {
                  // The failure card explaining the retry lives on the Summary tab.
                  _openSummaryTab();
                  detailProvider.reprocessConversation(appId: appId, scope: scope);
                }
              },
            );
          case 'SEGMENT_EDIT_FAILED':
          case 'SUMMARY_EDIT_FAILED':
            OmiFeedback.error(context, context.l10n.failedToSaveCheckConnection);
        }
      },
      showInfo: (info) {
        switch (info) {
          case 'REPROCESS_SUCCESS':
            if (detailProvider.reprocessedConversationId == detailProvider.conversationOrNull?.id) {
              OmiFeedback.confirm(context, context.l10n.conversationReprocessed);
            }
        }
      },
      child: Scaffold(
        key: scaffoldKey,
        backgroundColor: ios ? Colors.transparent : null,
        extendBody: true,
        appBar: AppBar(
          backgroundColor: ios ? Colors.transparent : null,
          surfaceTintColor: ios ? Colors.transparent : null,
          elevation: ios ? 0 : null,
          scrolledUnderElevation: ios ? 0 : null,
          automaticallyImplyLeading: false,
          leading: Center(
            child: ios
                ? OmiBackButton.circled(
                    color: HmColors.text,
                    fillColor: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                    border: Border.all(
                      color: HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder,
                      width: 1,
                    ),
                    boxShadow: HmColors.cardShadowForTheme,
                  )
                : const OmiBackButton.circled(),
          ),
          centerTitle: ios ? true : null,
          title: ios
              ? _TopAnalysisTranscriptTabs(
                  controller: _controller!,
                  onTap: (index) {
                    _hasExplicitTabSelection = true;
                    if (index == _transcriptTabIndex && _transcriptWasActive) _showTranscriptContent();
                  },
                )
              : null,
          titleSpacing: 0,
          actions: [_buildHeaderActions(context, detailProvider)],
        ),
        // Toasts float above the pinned Ask Omi bar instead of covering it.
        body: Builder(
          builder: (context) {
            final content = OmiFeedbackClearance(
              bottom: hasBar ? detailToastClearance(MediaQuery.viewPaddingOf(context).bottom) : 0,
              child: Stack(
                children: [
                  GestureDetector(
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.translucent,
                    // Tapping content closes an empty search. There is deliberately no horizontal
                    // gesture here: a sideways swipe moves between the tabs, never to another
                    // conversation (D2), and the iOS edge swipe always goes back.
                    onTap: _closeSearchIfEmpty,
                    child: Builder(builder: (context) {
                      final content = TabBarView(
                        controller: _controller,
                        children: [
                          SummaryTab(
                            initialSection: widget.initialTab == ConversationTab.tasks ? 1 : 0,
                            headerBuilder: ios ? (_) => title : null,
                            onOpenSource: openSource,
                            reviewEnabled: !widget.isFromOnboarding &&
                                widget.initialSeekStart == null &&
                                !widget.playRecordingStartMarker &&
                                selectedTab == ConversationTab.summary &&
                                !_controller!.indexIsChanging &&
                                !_isSearching &&
                                !_isSharing &&
                                !_isDownloadingAudio &&
                                !_reviewInterrupted,
                            searchQuery: _searchQuery,
                            currentResultIndex: getCurrentResultIndexForHighlighting(),
                            onTapWhenSearchEmpty: _closeSearchIfEmpty,
                            onOpenTranscript: _openTranscriptTab,
                            onOpenShareCard: () => _openShareCardStudio(context, context.read<ConversationDetailProvider>()),
                            es100Chapters: widget.es100Chapters,
                          ),
                          Column(
                            children: [
                              if (inlinePlayerWidget != null)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, OmiSpacing.xs),
                                  child: inlinePlayerWidget,
                                ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                                  child: TranscriptWidgets(
                                    searchQuery: _searchQuery,
                                    currentResultIndex: getCurrentResultIndexForHighlighting(),
                                    onTapWhenSearchEmpty: _closeSearchIfEmpty,
                                    heartSamples: heart,
                                    recordingStartedAt: conversation.startedAt,
                                    detailCardLayout: ios,
                                    selectTrigger: ios ? _transcriptSelectTrigger : null,
                                    hideInlineSelect: ios,
                                    onSegmentTap: (segment) async {
                                      if (selectedTab != ConversationTab.transcript) {
                                        setState(() {
                                          selectedTab = ConversationTab.transcript;
                                        });
                                        _controller!.animateTo(_transcriptTabIndex);
                                      }

                                      // Seek to segment start; playback keeps running past the segment end.
                                      if (_seekToSegmentCallback != null) {
                                        await _seekToSegmentCallback!(segment.start, segment.end,
                                            segmentId: segment.id);
                                      }
                                    },
                                    playbackController: _playbackController,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                      final deferred = conversation.processingDeferred
                          ? const Padding(padding: EdgeInsets.all(OmiSpacing.xs), child: ProcessingDeferredMarker())
                          : null;
                      final zh = Localizations.localeOf(context).languageCode == 'zh';
                      final activity = ConversationActivityStrip(
                        summaryTabVisible: selectedTab == ConversationTab.summary,
                        customActivityLabel:
                            _isWritingWiki ? (zh ? '正在同步到 Wiki，请稍候…' : 'Syncing to Wiki…') : null,
                      );
                      if (!ios) {
                        return Column(children: [
                          title,
                          if (deferred != null) deferred,
                          tabs,
                          activity,
                          Expanded(child: content)
                        ]);
                      }
                      return Column(
                        children: [
                          if (deferred != null) deferred,
                          activity,
                          Expanded(child: content),
                        ],
                      );
                    }),
                  ),

                  // Floating bottom bar — hidden while keyboard is up (e.g. inline summary edit). The page
                  // colour fades in behind it so text never runs under the bar.
                  if (MediaQuery.of(context).viewInsets.bottom == 0 && hasBar)
                    _DetailBarBackdrop(barBottom: detailFloatingBarBottom(MediaQuery.viewPaddingOf(context).bottom)),
                  if (MediaQuery.of(context).viewInsets.bottom == 0)
                    Positioned(
                      // Stable key so the body Stack's collection-`if` diff matches
                      // by identity, not by slot+type. Without it the surviving
                      // search-overlay Positioned below was being reused into this
                      // slot when the keyboard rose, tearing down the search
                      // TextField subtree and dropping the IME mid-frame.
                      key: const ValueKey('detail_floating_bottom_bar'),
                      bottom: detailFloatingBarBottom(MediaQuery.viewPaddingOf(context).bottom),
                      left: 0,
                      right: 0,
                      child: ConversationBottomBar(
                        onAudioInteraction: onAudioInteraction,
                        mode: ConversationBottomBarMode.detail,
                        onAskOmi: () => _openAskOmi(detailProvider),
                        selectedTab: selectedTab,
                        conversation: inlinePlayer ? null : conversation,
                        hasSegments: hasBar,
                        playbackController: inlinePlayer ? null : _playbackController,
                        onSeekFunctionReady: inlinePlayer ? null : seekReady,
                      ),
                    ),

                  // Search bar over the content
                  if (_isSearching)
                    Positioned(
                      // Stable key — same reason as the floating bottom bar above.
                      // Without it the keyboard pop-up flickered closed because
                      // the body Stack's diff was reusing this Positioned's
                      // element into the bar's slot and remounting the TextField.
                      key: const ValueKey('detail_search_overlay'),
                      top: 0,
                      left: 0,
                      right: 0,
                      child: DetailSearchBar(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        query: _searchQuery,
                        currentIndex: _currentSearchIndex,
                        totalResults: _totalSearchResults,
                        onChanged: _onSearchChanged,
                        onPrevious: () => _navigateSearch(false),
                        onNext: () => _navigateSearch(true),
                        onCancel: _closeSearch,
                      ),
                    ),
                ],
              ),
            );
            return content;
          },
        ),
      ),
    );
    return ios ? HmBackground(washHeight: 280, child: detail) : detail;
  }
}

class _TopAnalysisTranscriptTabs extends StatelessWidget {
  const _TopAnalysisTranscriptTabs({required this.controller, required this.onTap});

  final TabController controller;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final l10n = context.l10n;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.center,
        padding: EdgeInsets.zero,
        labelPadding: const EdgeInsets.symmetric(horizontal: 14),
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(color: HmColors.text, width: 2),
          borderRadius: const BorderRadius.all(Radius.circular(2)),
        ),
        dividerHeight: 0,
        labelColor: HmColors.text,
        unselectedLabelColor: HmColors.textSecondary,
        labelStyle: HmType.unit.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
        unselectedLabelStyle: HmType.unit.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        onTap: (index) {
          OmiHaptics.selection();
          onTap(index);
        },
        tabs: [
          Tab(
            key: const Key('conversation_tab_summary'),
            height: 40,
            text: zh ? 'AI分析' : l10n.summary,
          ),
          Tab(
            key: const Key('conversation_tab_transcript'),
            height: 40,
            text: zh ? '原文' : l10n.transcript,
          ),
        ],
      ),
    );
  }
}

/// Solid page colour from the screen edge up through the floating bar, fading out above it. Paint
/// only; a [Stack] child placed before the bar.
class _DetailBarBackdrop extends StatelessWidget {
  const _DetailBarBackdrop({required this.barBottom});

  /// Distance from the screen edge to the bar's bottom.
  final double barBottom;

  static const double _barHeight = detailFloatingBarHeight;
  static const double _fade = 28;

  @override
  Widget build(BuildContext context) {
    final height = barBottom + _barHeight + _fade;
    final page = defaultTargetPlatform == TargetPlatform.iOS ? HmColors.recordingPage : OmiColors.surface0;
    return Positioned(
      key: const ValueKey('detail_bar_backdrop'),
      left: 0,
      right: 0,
      bottom: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, _fade / height, 1],
              colors: [page.withValues(alpha: 0), page, page],
            ),
          ),
        ),
      ),
    );
  }
}

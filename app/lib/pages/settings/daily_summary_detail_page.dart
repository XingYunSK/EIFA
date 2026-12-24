import 'package:omi/services/app_review_service.dart';
import 'package:omi/widgets/app_review_prompt.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:flutter/material.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'package:omi/backend/http/api/conversations.dart' as conversations_api;
import 'package:omi/backend/http/api/users.dart'
    show deleteDailySummary, getDailySummary, regenerateDailySummary, setDailySummaryVisibility;
import 'package:omi/backend/http/api/conversations.dart' show ConversationApi;
import 'package:omi/backend/http/api/wiki_api.dart' show WikiApi, WikiPageDetail;
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/daily_summary.dart';
import 'package:omi/env/env.dart';
import 'package:omi/pages/conversations/background_conversations.dart';
import 'package:omi/pages/action_items/day_tasks_page.dart';
import 'package:omi/pages/conversation_detail/maps_util.dart';
import 'package:omi/pages/conversations/day_conversations_page.dart';
import 'package:omi/pages/conversations/widgets/daily_summaries_list.dart' show parseRecapDate;
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/es100/health_page.dart' show Es100HealthController;
import 'package:omi/pages/memories/widgets/wiki_pages.dart' show WikiPageDetailPage;
import 'package:omi/services/es100/health.dart' show Es100HealthMetric, Es100HealthSample;
import 'package:omi/services/recap_events.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/daily_summary_journey.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/share_links.dart';
import 'package:omi/utils/share_sheet.dart';
import 'package:omi/widgets/components/memory_review_card.dart';
import 'package:omi/widgets/omi_map_preview.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/other/temp.dart';

class DailySummaryDetailPage extends StatefulWidget {
  final String summaryId;
  final DailySummary? summary; // Can pass directly if already loaded

  final DayConversationsFetcher? dayConversationsFetcher;
  final DayTasksFetcher? dayTasksFetcher;
  final Es100HealthController? health;
  final List<ServerConversation>? dayConversations;
  final Future<WikiPageDetail> Function({required String topic, String? pageType, List<String>? conversationIds})?
      saveToWiki;

  const DailySummaryDetailPage({
    super.key,
    required this.summaryId,
    this.summary,
    this.dayConversationsFetcher,
    this.dayTasksFetcher,
    this.health,
    this.dayConversations,
    this.saveToWiki,
  });

  @override
  State<DailySummaryDetailPage> createState() => _DailySummaryDetailPageState();
}

class _DailySummaryDetailPageState extends State<DailySummaryDetailPage> with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  DailySummary? _summary;
  bool _isLoading = true;
  bool _isSharing = false;
  bool _isDeleting = false;
  bool _isRegenerating = false;
  bool _showAppBarTitle = false;
  String? _savingWikiKey;

  /// The day's background conversations: Home leaves them out, so the recap lists them.
  List<ServerConversation> _background = const [];
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;

  Color get _cardFill => HmColors.isDark ? HmColors.card : HmColors.glassStrong;
  Color get _cardBorder => HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder;

  void _onScroll() {
    final show = _scrollController.hasClients && _scrollController.offset > 80;
    if (show != _showAppBarTitle && mounted) {
      setState(() => _showAppBarTitle = show);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _animationController = AnimationController(duration: const Duration(milliseconds: 500), vsync: this);
    _fadeAnimation = CurvedAnimation(parent: _animationController, curve: Curves.easeOut);
    _loadSummary();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _loadSummary() async {
    if (widget.summary != null) {
      setState(() {
        _summary = widget.summary;
        _isLoading = false;
      });
      _animationController.forward();
      // Track page view
      PlatformManager.instance.analytics.dailySummaryDetailViewed(
        summaryId: widget.summaryId,
        date: widget.summary!.date,
        source: 'direct',
      );
      _loadBackground(widget.summary!);
      return;
    }

    final summary = await getDailySummary(widget.summaryId);
    if (mounted) {
      setState(() {
        _summary = summary;
        _isLoading = false;
      });
      _animationController.forward();
      // Track page view
      if (summary != null) {
        PlatformManager.instance.analytics.dailySummaryDetailViewed(
          summaryId: widget.summaryId,
          date: summary.date,
          source: 'api_fetch',
        );
        _loadBackground(summary);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Scaffold(
      backgroundColor: HmColors.page,
      extendBodyBehindAppBar: true,
      appBar: _isLoading || summary == null
          ? null
          : AppBar(
              backgroundColor: _showAppBarTitle
                  ? HmColors.page.withValues(alpha: HmColors.isDark ? 0.92 : 0.9)
                  : Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              leadingWidth: 58,
              leading: Center(
                child: OmiBackButton.circled(
                  fillColor: _cardFill,
                  color: HmColors.text,
                  border: Border.all(color: _cardBorder, width: 1),
                  boxShadow: HmColors.cardShadowForTheme,
                ),
              ),
              title: AnimatedOpacity(
                opacity: _showAppBarTitle ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: Text(
                  summary.headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HmType.cardTitle,
                ),
              ),
              actions: [
                Center(
                  child: HmGlassIconButton(
                    key: const ValueKey('daily_summary_regenerate_button'),
                    icon: _isRegenerating
                        ? const OmiSpinner(size: OmiSpinnerSize.small)
                        : Icon(Icons.auto_awesome_rounded, size: 17, color: HmColors.text),
                    label: context.l10n.regenerateRecap,
                    onPressed: _isRegenerating ? null : _regenerateRecap,
                  ),
                ),
                const SizedBox(width: 4),
                Center(
                  child: HmGlassIconButton(
                    icon: _isSharing
                        ? const OmiSpinner(size: OmiSpinnerSize.small)
                        : Icon(Icons.ios_share_rounded, size: 17, color: HmColors.text),
                    label: context.l10n.share,
                    onPressed: _isSharing ? null : _shareSummary,
                  ),
                ),
                const SizedBox(width: 4),
                Center(
                  child: HmGlassIconButton(
                    icon: _isDeleting
                        ? const OmiSpinner(size: OmiSpinnerSize.small)
                        : Icon(Icons.more_horiz_rounded, size: 18, color: HmColors.text),
                    label: zh ? '更多' : context.l10n.moreOptions,
                    onPressed: _isDeleting ? null : _showActionsSheet,
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
      body: HmBackground(
        child: _isLoading
            ? const OmiLoadingState()
            : summary == null
                ? _buildNotFound()
                : _buildContent(),
      ),
    );
  }

  Future<void> _shareSummary() async {
    final summary = _summary;
    if (summary == null || _isSharing) return;
    setState(() => _isSharing = true);
    try {
      final shared = await setDailySummaryVisibility(widget.summaryId);
      if (!shared) {
        if (mounted) OmiFeedback.error(context, context.l10n.failedToShareRecap);
        return;
      }
      final sid = newShareId();
      final url = recapShareUrl(widget.summaryId, sid: sid);
      final outcome = await SharePlus.instance.share(
        ShareParams(uri: Uri.parse(url), subject: summary.headline, sharePositionOrigin: shareSheetOrigin()),
      );
      final targetApp = outcome.status == ShareResultStatus.success ? shareTargetApp(outcome.raw) : null;
      PlatformManager.instance.analytics.track('Daily Summary Shared', properties: {
        'summary_id': widget.summaryId,
        'date': summary.date,
        'share_id': sid,
        if (targetApp != null) 'target_app': targetApp,
      });
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _openConversation(String? conversationId) async {
    if (conversationId == null || conversationId.isEmpty) return;

    // Track conversation click
    if (_summary != null) {
      PlatformManager.instance.analytics.dailySummaryConversationClicked(
        summaryId: widget.summaryId,
        conversationId: conversationId,
        source: 'daily_summary_detail',
      );
    }

    // Show loading indicator
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: OmiSpinner(size: OmiSpinnerSize.large)),
    );

    try {
      final conversation = await conversations_api.getConversationById(conversationId);
      if (!mounted) return;
      Navigator.pop(context); // Dismiss loading

      if (conversation != null) {
        routeToPage(context, ConversationDetailPage(conversation: conversation));
      }
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context); // Dismiss loading
      OmiFeedback.error(context, context.l10n.somethingWentWrong);
    }
  }

  /// Pops the page with ``{deleted: true, summaryId}`` so the caller list
  /// can optimistically remove the card without re-fetching.
  Future<void> _deleteRecap() async {
    if (_isDeleting) return;
    setState(() => _isDeleting = true);

    final success = await deleteDailySummary(widget.summaryId);
    // Announce before the mounted check: every recap surface must drop it, even if this page is gone.
    if (success) announceRecapDeleted(widget.summaryId);
    if (!mounted) return;

    final summary = _summary;
    const analyticsSource = 'daily_summary_detail';
    if (success) {
      PlatformManager.instance.analytics.dailySummaryDeleted(
        summaryId: widget.summaryId,
        date: summary?.date ?? '',
        source: analyticsSource,
      );
      OmiFeedback.confirm(context, context.l10n.recapDeletedSnackbar);
      Navigator.pop(context, {'deleted': true, 'summaryId': widget.summaryId});
    } else {
      PlatformManager.instance.analytics.dailySummaryDeleteFailed(
        summaryId: widget.summaryId,
        date: summary?.date ?? '',
        source: analyticsSource,
      );
      setState(() => _isDeleting = false);
      OmiFeedback.error(context, context.l10n.recapDeleteFailed);
    }
  }

  /// Bottom sheet menu opened by the SliverAppBar's 3-dot icon.
  Future<void> _showActionsSheet() async {
    if (_summary == null) return;
    await showOmiSheet<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, 0, OmiSpacing.md, OmiSpacing.md),
      builder: (sheetCtx) => OmiSettingsGroup(
        children: [
          OmiSettingsRow(
            leading: const Icon(Icons.refresh),
            title: context.l10n.regenerateRecap,
            showChevron: false,
            onTap: () {
              Navigator.pop(sheetCtx);
              _regenerateRecap();
            },
          ),
          OmiSettingsRow(
            leading: const Icon(Icons.delete_outline),
            title: context.l10n.deleteRecap,
            isDestructive: true,
            showChevron: false,
            onTap: () {
              Navigator.pop(sheetCtx);
              _confirmDelete();
            },
          ),
        ],
      ),
    );
  }

  /// Re-runs LLM generation server-side and overwrites the same doc in place.
  /// Keeps the page readable and scrollable with a non-blocking inline banner
  /// plus the top-right spinner instead of covering the screen with a modal.
  Future<void> _regenerateRecap() async {
    if (_isRegenerating || _summary == null) return;
    setState(() => _isRegenerating = true);

    final result = await regenerateDailySummary(widget.summaryId);
    if (!mounted) return;

    if (result.success && result.summary != null) {
      setState(() {
        _summary = result.summary;
        _isRegenerating = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
      OmiFeedback.confirm(context, context.l10n.recapRegeneratedSnackbar);
    } else {
      setState(() => _isRegenerating = false);
      final message = result.statusCode == 429
          ? (result.errorDetail ?? context.l10n.recapRegenerateCooldown)
          : result.statusCode == 400
              ? (result.errorDetail ?? context.l10n.recapRegenerateNoConversations)
              : context.l10n.recapRegenerateFailed;
      OmiFeedback.error(context, message);
    }
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDeleteRecapConfirmDialog(context);
    if (confirmed == true) {
      await _deleteRecap();
    }
  }

  Widget _buildNotFound() {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const OmiBackButton(),
          Expanded(
            child: OmiEmptyState(
              icon: Icons.inbox_outlined,
              title: context.l10n.summaryNotFound,
              action: OmiButton.secondary(
                label: context.l10n.goBack,
                size: OmiButtonSize.compact,
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    final summary = _summary!;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight + 8;
    return AppReviewPrompt(
      contentId: summary.id,
      moment: AppReviewMoment.dailySummaryRead,
      enabled: !_isLoading && !_isSharing && !_isDeleting && !_isRegenerating && summary.overview.trim().isNotEmpty,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: ListView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(20, topInset, 20, 96),
          children: [
            if (_isRegenerating) ...[
              HmCard(
                key: const ValueKey('daily_summary_regenerating_banner'),
                corners: HmCard.radiusMd,
                color: _cardFill,
                borderColor: _cardBorder,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                margin: EdgeInsets.zero,
                child: Row(
                  children: [
                    const OmiSpinner(size: OmiSpinnerSize.small),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        zh ? '正在重新生成全天总结…' : 'Regenerating daily recap…',
                        style: HmType.caption.copyWith(fontSize: 13, color: HmColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            _buildHeroCard(summary, zh: zh),
            if (_hasWearableHealth(summary)) ...[
              const SizedBox(height: 18),
              _buildWearableHealthSection(summary),
            ],
            if (summary.highlights.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildHighlightsSection(summary),
            ],
            if (summary.actionItems.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildActionItemsSection(summary),
            ],
            if (summary.unresolvedQuestions.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildUnresolvedQuestionsSection(summary),
            ],
            if (summary.decisionsMade.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildDecisionsMadeSection(summary),
            ],
            if (summary.memoriesLearned.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildMemoriesLearnedSection(summary),
            ],
            if (summary.knowledgeNuggets.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildKnowledgeNuggetsSection(summary),
            ] else if (summary.highlights.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildSaveDayToWikiCard(summary),
            ],
            if (summary.locations.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildLocationsMap(summary),
            ],
            if (_background.isNotEmpty) ...[
              const SizedBox(height: 22),
              _buildBackgroundSection(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeroCard(DailySummary summary, {required bool zh}) {
    return HmCard(
      corners: HmCard.radiusHero,
      color: _cardFill,
      borderColor: _cardBorder,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: HmColors.accent.withValues(alpha: HmColors.isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  zh ? '全天总结' : 'Daily Recap',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: HmColors.accent),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  summary.formattedDate,
                  style: HmType.caption.copyWith(fontSize: 12.5, color: HmColors.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: HmColors.isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF3F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(summary.dayEmoji, style: const TextStyle(fontSize: 22)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  summary.headline,
                  style: TextStyle(
                    color: HmColors.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ],
          ),
          if (summary.overview.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              summary.overview,
              style: TextStyle(color: HmColors.textSecondary, fontSize: 14.5, height: 1.6),
            ),
          ],
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 0.5, color: HmColors.divider),
          const SizedBox(height: 12),
          _buildStatsRow(summary),
        ],
      ),
    );
  }

  Widget _buildStatsRow(DailySummary summary) {
    final l10n = context.l10n;
    final recapDay = parseRecapDate(summary.date);
    final items = <Widget>[
      _buildStatItem(
        FontAwesomeIcons.message,
        '${summary.stats.totalConversations}',
        key: const ValueKey('recap_conversations_stat'),
        semanticsLabel: l10n.conversationCount(summary.stats.totalConversations),
        onTap: recapDay == null
            ? null
            : () => routeToPage(
                context, DayConversationsPage(date: recapDay, fetchConversations: widget.dayConversationsFetcher)),
      ),
      _buildStatItem(
        FontAwesomeIcons.clock,
        summary.stats.formattedDuration,
        semanticsLabel: '${l10n.durationLabel}, ${summary.stats.formattedDuration}',
      ),
      _buildStatItem(
        FontAwesomeIcons.circleCheck,
        '${summary.stats.actionItemsCount}',
        key: const ValueKey('recap_tasks_stat'),
        semanticsLabel: l10n.tasksCountLabel(summary.stats.actionItemsCount),
        onTap: recapDay == null
            ? null
            : () => routeToPage(context, DayTasksPage(date: recapDay, fetchTasks: widget.dayTasksFetcher)),
      ),
    ];
    if ((summary.stats.watchingMinutes ?? 0) > 0) {
      items.add(_buildStatItem(FontAwesomeIcons.eye, summary.stats.formattedWatchingDuration!));
    }
    if ((summary.stats.proactiveMoments ?? 0) > 0) {
      items.add(_buildStatItem(FontAwesomeIcons.bell, '${summary.stats.proactiveMoments}'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = items.length > 3 ? 3 : items.length;
        final itemWidth = (constraints.maxWidth - (columns - 1) * 8) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final item in items) SizedBox(width: itemWidth, child: item)],
        );
      },
    );
  }

  Widget _buildStatItem(FaIconData icon, String value, {Key? key, VoidCallback? onTap, String? semanticsLabel}) {
    final tile = Container(
      constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: HmColors.isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFF3F5F9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FaIcon(icon, color: HmColors.textSecondary, size: 13),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: HmColors.text, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 14),
          ],
        ],
      ),
    );
    if (onTap == null) {
      return KeyedSubtree(key: key, child: tile);
    }
    return Semantics(
      key: key,
      button: true,
      label: semanticsLabel,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(borderRadius: BorderRadius.circular(12), onTap: onTap, child: tile),
      ),
    );
  }

  // Format time from "17:00" to "5PM" format
  String _formatTimeTo12Hour(String? timeStr) {
    if (timeStr == null || timeStr.isEmpty) return '';
    final parts = timeStr.split(':');
    if (parts.length != 2) return timeStr;
    final hours = int.tryParse(parts[0]) ?? 0;
    final minutes = int.tryParse(parts[1]) ?? 0;
    final period = hours >= 12 ? 'PM' : 'AM';
    final hour12 = hours == 0 ? 12 : (hours > 12 ? hours - 12 : hours);
    if (minutes == 0) {
      return '$hour12$period';
    } else {
      return '$hour12:${minutes.toString().padLeft(2, '0')}$period';
    }
  }

  Widget _buildLocationsMap(DailySummary summary) {
    final timelineLocations = buildTimelineLocations(summary.locations, unknownLabel: context.l10n.unknown);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(context.l10n.yourDaysJourney),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: GestureDetector(
            onTap: () {
              if (summary.locations.isNotEmpty) {
                // Apple Maps cannot take waypoints via map_launcher, so the
                // preview opens the day's first stop; each timeline row below
                // opens its own stop.
                MapsUtil.launchMap(summary.locations.first.latitude, summary.locations.first.longitude);
              }
            },
            child: SizedBox(
              width: double.infinity,
              height: 200,
              child: OmiMapPreview(
                key: const ValueKey('daily_summary_journey_preview'),
                pins: [
                  for (final location in summary.locations)
                    OmiMapPin(latitude: location.latitude, longitude: location.longitude),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Timeline list
        ...timelineLocations.asMap().entries.map((entry) {
          final index = entry.key;
          final location = entry.value;

          return _buildTimelineItem(location, index);
        }),
      ],
    );
  }

  Widget _buildHighlightsSection(DailySummary summary) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(zh ? '核心主线' : context.l10n.highlights),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: HmCard.radiusMd,
            child: Column(
              children: [
                for (var i = 0; i < summary.highlights.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 16, endIndent: 16, color: HmColors.divider),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: summary.highlights[i].conversationIds.isEmpty
                          ? null
                          : () => _openConversation(summary.highlights[i].conversationIds.first),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: HmColors.isDark ? Colors.white.withValues(alpha: 0.07) : const Color(0xFFF3F5F9),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(summary.highlights[i].emoji, style: const TextStyle(fontSize: 18)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    summary.highlights[i].topic,
                                    style: TextStyle(color: HmColors.text, fontSize: 15, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    summary.highlights[i].summary,
                                    style: TextStyle(color: HmColors.textSecondary, fontSize: 13.5, height: 1.45),
                                  ),
                                ],
                              ),
                            ),
                            if (summary.highlights[i].conversationIds.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6, left: 4),
                                child: Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 18),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionItemsSection(DailySummary summary) {
    final incompleteItems = summary.actionItems.where((i) => !i.completed).toList();
    final completedItems = summary.actionItems.where((i) => i.completed).toList();
    final ordered = [...incompleteItems, ...completedItems];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _buildSectionTitle(context.l10n.tasks),
            const Spacer(),
            if (completedItems.isNotEmpty)
              Text(
                '${completedItems.length}/${summary.actionItems.length}',
                style: HmType.caption.copyWith(color: HmColors.textTertiary, fontSize: 13),
              ),
          ],
        ),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: HmCard.radiusMd,
            child: Column(
              children: [
                for (var i = 0; i < ordered.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 48, endIndent: 16, color: HmColors.divider),
                  _buildActionItemRow(ordered[i]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionItemRow(ActionItemSummary item) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: item.sourceConversationId == null ? null : () => _openConversation(item.sourceConversationId),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.completed ? Colors.green.withValues(alpha: 0.18) : Colors.transparent,
                  border: Border.all(color: item.completed ? Colors.green : HmColors.textTertiary, width: 1.5),
                ),
                child: item.completed ? const Icon(Icons.check, color: Colors.green, size: 13) : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  item.description,
                  style: TextStyle(
                    color: item.completed ? HmColors.textTertiary : HmColors.text,
                    fontSize: 14.5,
                    height: 1.4,
                    decoration: item.completed ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              if (item.sourceConversationId != null)
                Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUnresolvedQuestionsSection(DailySummary summary) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(zh ? '待跟进事项' : context.l10n.unresolvedQuestions),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: HmCard.radiusMd,
            child: Column(
              children: [
                for (var i = 0; i < summary.unresolvedQuestions.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 44, endIndent: 16, color: HmColors.divider),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: summary.unresolvedQuestions[i].conversationId == null
                          ? null
                          : () => _openConversation(summary.unresolvedQuestions[i].conversationId),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(Icons.radio_button_unchecked_rounded, size: 16, color: HmColors.warning),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                summary.unresolvedQuestions[i].question,
                                style: TextStyle(color: HmColors.text, fontSize: 14.5, height: 1.45),
                              ),
                            ),
                            if (summary.unresolvedQuestions[i].conversationId != null)
                              Padding(
                                padding: const EdgeInsets.only(left: 4, top: 2),
                                child: Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 18),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDecisionsMadeSection(DailySummary summary) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(zh ? '已拍板与承诺' : context.l10n.decisions),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: HmCard.radiusMd,
            child: Column(
              children: [
                for (var i = 0; i < summary.decisionsMade.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 44, endIndent: 16, color: HmColors.divider),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: summary.decisionsMade[i].conversationId == null
                          ? null
                          : () => _openConversation(summary.decisionsMade[i].conversationId),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(Icons.check_circle_outline_rounded, size: 16, color: HmColors.accent),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                summary.decisionsMade[i].decision,
                                style: TextStyle(color: HmColors.text, fontSize: 14.5, height: 1.45),
                              ),
                            ),
                            if (summary.decisionsMade[i].conversationId != null)
                              Padding(
                                padding: const EdgeInsets.only(left: 4, top: 2),
                                child: Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 18),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The same review rows the day-summary chat card shows, so a verdict cast
  /// in either place lands on the same memory. Placed before the LLM-prose
  /// learnings, which stay exactly as they were.
  Widget _buildMemoriesLearnedSection(DailySummary summary) {
    return MemoryReviewCard(
      items: summary.memoriesLearned,
      source: MemoryReviewSource.dailySummaryDetail,
      impressionKey: summary.id.isNotEmpty ? summary.id : widget.summaryId,
    );
  }

  bool _hasWearableHealth(DailySummary summary) {
    final health = widget.health;
    final day = parseRecapDate(summary.date);
    if (health == null || day == null) return false;
    final record = health.recordFor(day);
    if (record == null) return false;
    final data = record.data;
    return data.samplesFor(Es100HealthMetric.heart).isNotEmpty ||
        data.samplesFor(Es100HealthMetric.stress).isNotEmpty ||
        data.readings[Es100HealthMetric.sleep] != null ||
        data.readings[Es100HealthMetric.steps] != null;
  }

  Widget _buildWearableHealthSection(DailySummary summary) {
    final health = widget.health!;
    final day = parseRecapDate(summary.date)!;
    final data = health.recordFor(day)!.data;
    final zh = Localizations.localeOf(context).languageCode == 'zh';

    final heartSamples = data.samplesFor(Es100HealthMetric.heart);
    final stressSamples = data.samplesFor(Es100HealthMetric.stress);
    final sleepMinutes = int.tryParse(data.readings[Es100HealthMetric.sleep]?.value ?? '');
    final steps = int.tryParse(data.readings[Es100HealthMetric.steps]?.value ?? '');

    final pills = <(IconData, Color, String)>[];
    if (heartSamples.isNotEmpty) {
      final values = heartSamples.map((s) => s.value);
      final minHr = values.reduce((a, b) => a < b ? a : b);
      final maxHr = values.reduce((a, b) => a > b ? a : b);
      pills.add((Icons.favorite_rounded, const Color(0xFFEF4444), '$minHr–$maxHr BPM'));
    }
    if (stressSamples.isNotEmpty) {
      final values = stressSamples.map((s) => s.value).toList();
      final avgStress = (values.reduce((a, b) => a + b) / values.length).round();
      final maxStress = values.reduce((a, b) => a > b ? a : b);
      pills.add((
        Icons.bolt_rounded,
        const Color(0xFFF59E0B),
        zh ? '压力均 $avgStress / 峰 $maxStress' : 'Stress $avgStress / peak $maxStress',
      ));
    }
    if (sleepMinutes != null && sleepMinutes > 0) {
      final h = sleepMinutes ~/ 60;
      final m = sleepMinutes % 60;
      final label = h > 0 ? (m > 0 ? '${h}h ${m}m' : '${h}h') : '${m}m';
      pills.add((Icons.bedtime_rounded, const Color(0xFF6366F1), zh ? '睡眠 $label' : 'Sleep $label'));
    }
    if (steps != null && steps > 0) {
      pills.add((Icons.directions_walk_rounded, const Color(0xFF10B981), zh ? '$steps 步' : '$steps steps'));
    }

    final peaks = <({ServerConversation conversation, String label, int score, Color color, IconData icon})>[];
    for (final conv in widget.dayConversations ?? const <ServerConversation>[]) {
      final hrDuring = health.samplesDuring(conv, Es100HealthMetric.heart);
      final stressDuring = health.samplesDuring(conv, Es100HealthMetric.stress);
      Es100HealthSample? maxHr;
      for (final s in hrDuring) {
        if (maxHr == null || s.value > maxHr.value) maxHr = s;
      }
      Es100HealthSample? maxStress;
      for (final s in stressDuring) {
        if (maxStress == null || s.value > maxStress.value) maxStress = s;
      }
      if (maxHr != null && maxHr.value >= 85) {
        peaks.add((
          conversation: conv,
          label: zh ? '心率峰值 ${maxHr.value} BPM' : 'HR peak ${maxHr.value} BPM',
          score: maxHr.value,
          color: const Color(0xFFEF4444),
          icon: Icons.favorite_rounded,
        ));
      } else if (maxStress != null && maxStress.value >= 55) {
        peaks.add((
          conversation: conv,
          label: zh ? '压力峰值 ${maxStress.value}' : 'Stress peak ${maxStress.value}',
          score: maxStress.value,
          color: const Color(0xFFF59E0B),
          icon: Icons.bolt_rounded,
        ));
      }
    }
    peaks.sort((a, b) => b.score.compareTo(a.score));
    final topPeaks = peaks.take(2).toList();

    return Column(
      key: const ValueKey('daily_summary_wearable_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(zh ? '身心状态与高压瞬间' : 'Body & Peak Moments'),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: const EdgeInsets.all(14),
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pills.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (icon, color, text) in pills)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: HmColors.isDark ? 0.16 : 0.09),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 14, color: color),
                            const SizedBox(width: 5),
                            Text(
                              text,
                              style: TextStyle(color: HmColors.text, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              for (var i = 0; i < topPeaks.length; i++) ...[
                if (pills.isNotEmpty || i > 0) ...[
                  const SizedBox(height: 10),
                  Divider(height: 1, thickness: 0.5, color: HmColors.divider),
                ],
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _openConversation(topPeaks[i].conversation.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(topPeaks[i].icon, size: 15, color: topPeaks[i].color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${topPeaks[i].label} · ${topPeaks[i].conversation.structured.title.trim()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: HmColors.text, fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 17),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _saveInsightToWiki({
    required String key,
    required String topic,
    String pageType = 'methodology',
    List<String>? conversationIds,
  }) async {
    final cleanTopic = topic.trim();
    if (cleanTopic.isEmpty || _savingWikiKey != null) return;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    setState(() => _savingWikiKey = key);
    try {
      final saver = widget.saveToWiki ??
          ({required String topic, String? pageType, List<String>? conversationIds}) => WikiApi.compileTopic(
                topic: topic,
                pageType: pageType,
                conversationIds: conversationIds,
              );
      final clippedTopic = cleanTopic.length > 48 ? cleanTopic.substring(0, 48) : cleanTopic;
      final detail = await saver(
        topic: clippedTopic,
        pageType: pageType,
        conversationIds: conversationIds?.where((id) => id.trim().isNotEmpty).toList(),
      );
      if (!mounted) return;
      OmiFeedback.confirm(context, zh ? '已存入 LLM Wiki' : 'Saved to LLM Wiki');
      await routeToPage(context, WikiPageDetailPage(pageId: detail.id, initialPage: detail));
    } catch (_) {
      if (mounted) OmiFeedback.error(context, zh ? '存入 Wiki 失败，请重试' : 'Could not save to Wiki.');
    } finally {
      if (mounted) setState(() => _savingWikiKey = null);
    }
  }

  Widget _buildSaveDayToWikiCard(DailySummary summary) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final saving = _savingWikiKey == 'day_all';
    final convIds = <String>{
      for (final h in summary.highlights) ...h.conversationIds,
      for (final d in summary.decisionsMade)
        if (d.conversationId != null) d.conversationId!,
    }.toList();
    return HmCard(
      corners: HmCard.radiusMd,
      color: _cardFill,
      borderColor: _cardBorder,
      padding: const EdgeInsets.all(16),
      margin: EdgeInsets.zero,
      child: Row(
        children: [
          Icon(Icons.auto_stories_rounded, color: HmColors.accent, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              zh ? '将今天的核心收获沉淀进个人 Wiki' : 'Save today’s key takeaways to your Wiki',
              style: TextStyle(color: HmColors.text, fontSize: 14.5, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 10),
          OmiButton(
            key: const ValueKey('daily_summary_save_wiki_day'),
            label: saving ? (zh ? '沉淀中' : 'Saving') : (zh ? '存入 Wiki' : 'Save'),
            isLoading: saving,
            size: OmiButtonSize.compact,
            colors: OmiButtonColors(background: HmColors.accent, foreground: Colors.white),
            onPressed: _savingWikiKey != null
                ? null
                : () => _saveInsightToWiki(
                      key: 'day_all',
                      topic: summary.headline,
                      conversationIds: convIds,
                    ),
          ),
        ],
      ),
    );
  }

  Widget _buildKnowledgeNuggetsSection(DailySummary summary) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(zh ? '今日洞察' : context.l10n.learnings),
        const SizedBox(height: 10),
        HmCard(
          corners: HmCard.radiusMd,
          color: _cardFill,
          borderColor: _cardBorder,
          padding: EdgeInsets.zero,
          margin: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: HmCard.radiusMd,
            child: Column(
              children: [
                for (var i = 0; i < summary.knowledgeNuggets.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 16, endIndent: 16, color: HmColors.divider),
                  Builder(builder: (context) {
                    final k = summary.knowledgeNuggets[i];
                    final itemKey = 'nugget_$i';
                    final saving = _savingWikiKey == itemKey;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: k.conversationId == null ? null : () => _openConversation(k.conversationId),
                              child: Text(
                                k.insight,
                                style: TextStyle(color: HmColors.text, fontSize: 14, height: 1.5),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: InkWell(
                              key: ValueKey('daily_summary_save_wiki_$i'),
                              borderRadius: BorderRadius.circular(999),
                              onTap: _savingWikiKey != null
                                  ? null
                                  : () => _saveInsightToWiki(
                                        key: itemKey,
                                        topic: k.insight,
                                        conversationIds: k.conversationId != null ? [k.conversationId!] : null,
                                      ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                                decoration: BoxDecoration(
                                  color: HmColors.accent.withValues(alpha: HmColors.isDark ? 0.22 : 0.11),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (saving)
                                      const OmiSpinner(size: OmiSpinnerSize.small)
                                    else
                                      Icon(Icons.auto_stories_rounded, size: 12, color: HmColors.accent),
                                    const SizedBox(width: 4),
                                    Text(
                                      saving ? (zh ? '沉淀中' : 'Saving') : (zh ? '存入 Wiki' : 'Save'),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: HmColors.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _loadBackground(DailySummary summary) async {
    final day = parseRecapDate(summary.date);
    if (day == null) return;
    final (start, end) = dayDateBounds(day);
    final fetch =
        widget.dayConversationsFetcher ?? fetchDayConversations(ConversationApi(baseUrl: Env.apiBaseUrl ?? ''));
    try {
      final result = await fetch(startDate: start, endDate: end);
      if (!mounted || !result.ok) return;
      setState(() => _background = result.items.where(leftToDailyRecap).toList());
    } catch (_) {
      // The section is a convenience; the recap reads fine without it.
    }
  }

  Widget _buildBackgroundSection() {
    final l10n = context.l10n;
    return Column(
      key: const ValueKey('recap_background_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(l10n.recapInTheBackground),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.lgAll),
          child: Column(
            children: [
              for (var i = 0; i < _background.length; i++)
                _buildBackgroundRow(_background[i], last: i == _background.length - 1),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBackgroundRow(ServerConversation conversation, {required bool last}) {
    final seconds = conversation.getDurationInSeconds();
    final length = OmiDuration.compact(seconds < 60 ? seconds : (seconds ~/ 60) * 60, context.l10n);
    final title = conversation.structured.title.trim();
    return InkWell(
      onTap: () => routeToPage(context, ConversationDetailPage(conversation: conversation)),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: OmiColors.border, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: OmiType.subhead.copyWith(color: OmiColors.textSecondary),
              ),
            ),
            const SizedBox(width: 12),
            Text(length, style: OmiType.footnote.copyWith(color: OmiColors.textTertiary)),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        title,
        style: TextStyle(color: HmColors.text, fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: -0.1),
      ),
    );
  }

  Widget _buildTimelineItem(TimelineLocation location, int index) {
    final startFormatted = _formatTimeTo12Hour(location.startTime);
    final endFormatted = _formatTimeTo12Hour(location.endTime);
    final timeText = startFormatted.isNotEmpty
        ? (endFormatted.isNotEmpty && startFormatted != endFormatted
            ? '$startFormatted - $endFormatted'
            : startFormatted)
        : '';

    final semanticsLabel = timeText.isEmpty ? location.shortName : '${location.shortName}, $timeText';

    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: semanticsLabel,
      onTap: () => MapsUtil.launchMap(location.latitude, location.longitude),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => MapsUtil.launchMap(location.latitude, location.longitude),
        child: Container(
          key: ValueKey('daily_summary_location_row_$index'),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          decoration: BoxDecoration(
            color: _cardFill,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _cardBorder, width: 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      location.shortName,
                      style: TextStyle(
                        color: HmColors.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    if (timeText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          FaIcon(FontAwesomeIcons.clock, color: HmColors.textTertiary, size: 11),
                          const SizedBox(width: 4),
                          Text(timeText, style: TextStyle(color: HmColors.textTertiary, fontSize: 12.5)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// Platform-aware "Delete this recap?" confirm. Returns ``true`` when the
/// user taps the destructive action. Lifted to a free function so the list
/// page's swipe handler can fire the same dialog without instantiating the
/// detail page state.
/// Confirms deleting a daily recap. A recap cannot be restored, so this always asks.
Future<bool?> showDeleteRecapConfirmDialog(BuildContext context) {
  final l10n = context.l10n;
  return showOmiConfirm(
    context,
    title: l10n.deleteRecapConfirmTitle,
    message: l10n.deleteRecapConfirmBody,
    confirmLabel: l10n.deleteRecapAction,
    destructive: true,
  );
}

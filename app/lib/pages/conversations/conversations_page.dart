import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:provider/provider.dart';
import 'package:omi/widgets/shimmer_with_timeout.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'package:omi/backend/http/api/daily_summary_creation.dart';
import 'package:omi/backend/http/api/users.dart' show getDailySummaries;
import 'package:omi/backend/http/api_result.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/daily_summary.dart';
import 'package:omi/pages/settings/daily_summary_detail_page.dart';
import 'package:omi/services/recap_events.dart';
import 'package:omi/pages/capture/widgets/widgets.dart';
import 'package:omi/pages/held_audio/held_audio_views.dart';
import 'package:omi/pages/on_device/on_device_queue_banner.dart';
import 'package:omi/pages/conversations/widgets/processing_capture.dart';
import 'package:omi/pages/conversations/on_the_way_page.dart';
import 'package:omi/pages/conversations/sync_pending_work.dart';
import 'package:omi/pages/conversations/widgets/capture_continuity_dogfood_banner.dart';
import 'package:omi/pages/review/widgets/review_entry_card.dart';
import 'package:omi/pages/episodes/episode_presentation.dart';
import 'package:omi/pages/es100/device_page.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_health.dart';
import 'package:omi/pages/memories/widgets/memory_graph_page.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/providers/sync_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/services/es100/recording_sync.dart';
import 'package:omi/services/wals/wal.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/other/temp.dart';
import 'live_episode_visibility.dart';
import 'home_rows.dart';
import 'package:omi/pages/episodes/live_episode_row.dart';
import 'package:omi/providers/capture_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/episode_provider.dart';
import 'package:omi/services/capture/empty_recording_notice.dart';
import 'package:omi/providers/local_recordings_provider.dart';
import 'package:omi/providers/review_provider.dart';
import 'package:omi/services/pending_work/pending_work_store.dart';
import 'package:omi/models/local_recording.dart';
import 'package:omi/utils/logger.dart';
import 'package:omi/backend/http/api_presentation.dart';
import 'package:omi/backend/http/conversation_api_contract.dart';
import 'package:omi/pages/conversations/widgets/conversations_group_widget.dart';
import 'package:omi/pages/conversations/background_conversations.dart';
import 'package:omi/pages/conversations/widgets/processing_conversation_row.dart';
import 'package:omi/pages/conversations/widgets/conversation_list_item.dart';
import 'package:omi/pages/conversations/widgets/date_list_item.dart';
import 'package:omi/pages/conversations/widgets/memory_calendar_sheet.dart';
import 'package:omi/pages/conversations/widgets/noise_fold_line.dart';
import 'package:omi/pages/conversations/widgets/empty_conversations.dart';
import 'package:omi/pages/conversations/widgets/recording_list_item.dart';
import 'package:omi/pages/home/widgets/home_daily_recaps.dart';
import 'package:omi/pages/home/widgets/home_daily_recaps_setting.dart';
import 'package:omi/pages/settings/widgets/yearly_switch.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

import 'package:omi/widgets/home_bottom_bar.dart';

part 'conversations_processing_rows.dart';

class DaySummaryHeaderAction extends StatelessWidget {
  const DaySummaryHeaderAction({
    super.key,
    required this.generating,
    required this.onTap,
  });

  final bool generating;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: generating ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: HmColors.isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF1F3F7),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (generating) ...[
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(strokeWidth: 1.5, color: HmColors.textSecondary),
                ),
                const SizedBox(width: 4),
              ],
              Text(
                generating ? (zh ? '总结中' : 'Working') : (zh ? '总结' : 'Recap'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: HmColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DayFullSummaryRow extends StatelessWidget {
  const DayFullSummaryRow({
    super.key,
    required this.summary,
    required this.generating,
    required this.onTap,
  });

  final DailySummary? summary;
  final bool generating;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final existing = summary;
    return Material(
      color: HmColors.isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8F9FC),
      child: InkWell(
        onTap: (existing == null && generating) ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 48,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      zh ? '全天' : 'Recap',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: HmColors.textSecondary,
                        height: 1.2,
                      ),
                      maxLines: 1,
                      softWrap: false,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      zh ? '总结' : 'Daily',
                      style: const TextStyle(
                        fontSize: 11,
                        color: HmColors.textTertiary,
                        height: 1.15,
                      ),
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  existing != null
                      ? existing.headline
                      : generating
                          ? (zh ? '正在提炼…' : 'Generating…')
                          : (zh ? '生成全天总结' : 'Generate daily summary'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    height: 1.28,
                    fontWeight: existing != null ? FontWeight.w600 : FontWeight.w500,
                    color: existing != null ? HmColors.text : HmColors.textSecondary,
                  ),
                ),
              ),
              if (existing != null && generating) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.5, color: HmColors.textSecondary),
                ),
              ],
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, size: 18, color: HmColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

String _conversationDateRangeLabel(BuildContext context, DateTime start, DateTime? end) {
  final dates = OmiDateFormat.of(context);
  if (end == null || (start.year == end.year && start.month == end.month && start.day == end.day)) {
    return dates.date(start);
  }
  return '${dates.date(start)} – ${dates.date(end)}';
}

enum _ConversationListRowKind {
  topSpacer,
  dateHeader,
  liveEpisode,
  processing,
  conversation,
  recording,
  health,
  noiseFold,
  shortRecordingFold,
  groupSpacer
}

typedef _ConversationListRow = ({
  _ConversationListRowKind kind,
  DateTime date,
  bool isFirst,
  ServerConversation? conversation,
  LocalRecording? recording,
  int conversationIndex,
});

typedef _ConversationPageSnapshot = ({
  List<ServerConversation> conversations,
  Map<DateTime, List<ServerConversation>> groupedConversations,
  List<ServerConversation> processingConversations,
  List<LocalRecording> recordings,
  String previousQuery,
  String? selectedFolderId,
  String? selectedSpeakerId,
  DateTime? selectedStartDate,
  DateTime? selectedEndDate,
  bool showStarredOnly,
  bool isSelectionModeActive,
  bool isLoadingConversations,
  bool isFetchingConversations,
  bool isAwaitingInitialFetchRetry,
  ApiViewPhase apiViewPhase,
  int conversationIdentitySignature,
  int processingIdentitySignature,
  int recordingIdentitySignature,
  int noiseFoldSignature,
  int pendingDeleteCount,
  HomeEmptyExplanation homeEmptyExplanation,
});

int _identitySignature(Iterable<Object> values) => Object.hashAll(values.map(identityHashCode));

/// Whether a failed page request should release the scroll request latch so
/// the same server offset can be retried.
bool shouldReleaseConversationLoadMoreLatch({
  required String? currentRequestKey,
  required String requestKey,
  required bool succeeded,
}) =>
    !succeeded && currentRequestKey == requestKey;

String conversationLoadMoreFilterKey({
  required String query,
  required String? folderId,
  required String? speakerId,
  required DateTime? startDate,
  required DateTime? endDate,
  required bool starredOnly,
  required bool discarded,
  required bool shortOnly,
  required int shortThreshold,
}) =>
    [
      query,
      folderId ?? '',
      speakerId ?? '',
      startDate?.toIso8601String() ?? '',
      endDate?.toIso8601String() ?? '',
      starredOnly,
      discarded,
      shortOnly,
      shortThreshold,
    ].join('|');

_ConversationPageSnapshot _conversationPageSnapshot(
  ConversationProvider conversations,
  LocalRecordingsProvider recordings,
) {
  return (
    conversations: conversations.conversations,
    groupedConversations: conversations.groupedConversations,
    processingConversations: conversations.processingConversations,
    recordings: recordings.recordings,
    previousQuery: conversations.previousQuery,
    selectedFolderId: conversations.selectedFolderId,
    selectedSpeakerId: conversations.selectedSpeakerId,
    selectedStartDate: conversations.selectedStartDate,
    selectedEndDate: conversations.selectedEndDate,
    showStarredOnly: conversations.showStarredOnly,
    isSelectionModeActive: conversations.isSelectionModeActive,
    isLoadingConversations: conversations.isLoadingConversations,
    isFetchingConversations: conversations.isFetchingConversations,
    isAwaitingInitialFetchRetry: conversations.isAwaitingInitialFetchRetry,
    apiViewPhase: conversations.apiViewState.phase,
    conversationIdentitySignature: _identitySignature(conversations.conversations),
    processingIdentitySignature: _identitySignature(conversations.processingConversations),
    recordingIdentitySignature: _identitySignature(recordings.recordings),
    noiseFoldSignature: Object.hash(
        identityHashCode(conversations.foldedNoiseCounts),
        Object.hashAll(conversations.foldedNoiseByDate.keys),
        Object.hashAllUnordered(conversations.revealedNoiseDates)),
    pendingDeleteCount: conversations.memoriesToDelete.length,
    homeEmptyExplanation: conversations.homeEmptyExplanation,
  );
}

List<_ConversationListRow> _buildConversationListRows({
  required List<DateTime> dates,
  required Map<DateTime, List<ServerConversation>> conversationsByDate,
  required Map<DateTime, List<LocalRecording>> recordingsByDate,
  Set<String> processingIds = const {},
  Map<DateTime, int> foldedNoiseCounts = const {},
  Map<DateTime, List<ServerConversation>> foldedNoiseByDate = const {},
  Set<DateTime> revealedNoiseDates = const {},
  Set<DateTime> revealedShortRecordingDates = const {},
  Map<DateTime, List<TodayHealthEvent>> healthEventsByDay = const {},
  bool useEs100RecordingStart = false,
}) {
  final rows = <_ConversationListRow>[];
  var hasRenderedDate = false;

  for (var dateIndex = 0; dateIndex < dates.length; dateIndex++) {
    final date = dates[dateIndex];
    final folded = foldedNoiseByDate[date] ?? const <ServerConversation>[];
    final shown = conversationsByDate[date] ?? const <ServerConversation>[];
    final shortCount = useEs100RecordingStart
        ? shown.where((c) => !processingIds.contains(c.id) && _isShortUnstructuredRecording(c)).length
        : 0;
    final visible = shortCount == 0 || revealedShortRecordingDates.contains(date)
        ? shown
        : shown.where((c) => processingIds.contains(c.id) || !_isShortUnstructuredRecording(c)).toList();
    // Revealed clips take their place in the day's timeline, not a pile at its end.
    final conversations = revealedNoiseDates.contains(date) && folded.isNotEmpty
        ? ([
            ...visible,
            for (final c in folded)
              if (c.isFoldedNoise && !shown.any((s) => s.id == c.id)) c,
            // omi-perf-allow: sort-in-build -- one revealed day's rows, only while that day is revealed
          ]..sort((x, y) => y.createdAt.compareTo(x.createdAt)))
        : visible;
    final recordings = recordingsByDate[date] ?? const <LocalRecording>[];
    final entries = buildConversationGroupEntries(
      conversations: conversations,
      recordings: recordings,
      occurrence:
          useEs100RecordingStart ? (conversation) => conversation.es100RecordingStart ?? conversation.occurredAt : null,
    );
    final dayHealth = healthEventsByDay[date] ?? const <TodayHealthEvent>[];
    final conversationIndexes = <String, int>{
      for (var index = 0; index < conversations.length; index++) conversations[index].id: index,
    };
    final foldedCount = foldedNoiseCounts[date] ?? folded.length;
    if (entries.isEmpty && dayHealth.isEmpty && foldedCount == 0 && shortCount == 0) continue;

    if (!hasRenderedDate) {
      rows.add((
        kind: _ConversationListRowKind.topSpacer,
        date: date,
        isFirst: true,
        conversation: null,
        recording: null,
        conversationIndex: -1,
      ));
    }
    rows.add((
      kind: _ConversationListRowKind.dateHeader,
      date: date,
      isFirst: !hasRenderedDate,
      conversation: null,
      recording: null,
      conversationIndex: -1,
    ));

    var healthIndex = 0;
    void addHealthRow() {
      rows.add((
        kind: _ConversationListRowKind.health,
        date: date,
        isFirst: false,
        conversation: null,
        recording: null,
        conversationIndex: healthIndex++,
      ));
    }

    void addHealthBefore(DateTime time) {
      while (healthIndex < dayHealth.length) {
        final healthTime = dayHealth[healthIndex].time;
        if (healthTime == null || !healthTime.isAfter(time)) break;
        addHealthRow();
      }
    }

    for (final entry in entries) {
      addHealthBefore(entry.time);
      final conversation = entry.conversation;
      final recording = entry.recording;
      if (conversation != null) {
        rows.add((
          kind: processingIds.contains(conversation.id)
              ? _ConversationListRowKind.processing
              : _ConversationListRowKind.conversation,
          date: date,
          isFirst: false,
          conversation: conversation,
          recording: null,
          conversationIndex: conversationIndexes[conversation.id] ?? -1,
        ));
      } else {
        rows.add((
          kind: _ConversationListRowKind.recording,
          date: date,
          isFirst: false,
          conversation: null,
          recording: recording,
          conversationIndex: -1,
        ));
      }
    }
    while (healthIndex < dayHealth.length) {
      addHealthRow();
    }

    if (foldedCount > 0) {
      rows.add((
        kind: _ConversationListRowKind.noiseFold,
        date: date,
        isFirst: false,
        conversation: null,
        recording: null,
        conversationIndex: foldedCount,
      ));
    }
    if (shortCount > 0) {
      rows.add((
        kind: _ConversationListRowKind.shortRecordingFold,
        date: date,
        isFirst: false,
        conversation: null,
        recording: null,
        conversationIndex: shortCount,
      ));
    }

    rows.add((
      kind: _ConversationListRowKind.groupSpacer,
      date: date,
      isFirst: false,
      conversation: null,
      recording: null,
      conversationIndex: -1,
    ));
    hasRenderedDate = true;
  }

  return rows;
}

bool _isShortUnstructuredRecording(ServerConversation conversation) {
  final notes = conversation.structured;
  if (conversation.status != ConversationStatus.completed ||
      conversation.isLocked ||
      conversation.isHiddenFromDefaultList ||
      conversation.processingDeferred ||
      conversation.calendarEvent != null ||
      conversation.starred ||
      notes.isHighlight ||
      notes.overview.trim().isNotEmpty ||
      notes.sections.isNotEmpty ||
      notes.noteClaims.isNotEmpty ||
      notes.actionItems.isNotEmpty ||
      notes.events.isNotEmpty) {
    return false;
  }
  final speech = conversation.transcriptSegments.where((segment) => segment.text.trim().isNotEmpty);
  final totalRunes = speech.fold<int>(0, (sum, segment) => sum + segment.text.trim().runes.length);
  return totalRunes <= 24;
}

/// [rows] with the live episode right under today's header. With no today in the list,
/// the episode opens Today itself, carrying its own header.
/// [byDate] without the conversations Home leaves to the daily recap (background notes,
/// David 2026-10-23). Days left empty drop out when the rows are built.
Map<DateTime, List<ServerConversation>> _withoutBackground(
  Map<DateTime, List<ServerConversation>> byDate, {
  required bool keepEs100Recordings,
}) =>
    {
      for (final entry in byDate.entries)
        entry.key: [
          for (final c in entry.value)
            if ((keepEs100Recordings && c.es100RecordingId != null) || !leftToDailyRecap(c)) c,
        ],
    };

bool _isLockedRow(List<_ConversationListRow> rows, int index) =>
    index >= 0 &&
    index < rows.length &&
    rows[index].kind == _ConversationListRowKind.conversation &&
    rows[index].conversation!.isLocked;

/// For a locked conversation row in a run of two or more consecutive locked rows (one day): the
/// whole run when [index] starts it, an empty list when an earlier row already drew it, and null
/// for any other row, which draws itself.
List<ServerConversation>? _lockedRunAt(List<_ConversationListRow> rows, int index) {
  if (!_isLockedRow(rows, index)) return null;
  if (_isLockedRow(rows, index - 1)) return const [];
  var end = index + 1;
  while (_isLockedRow(rows, end)) {
    end++;
  }
  if (end - index < 2) return null;
  return [for (var i = index; i < end; i++) rows[i].conversation!];
}

/// Home: the live capture row, the Daily Recaps row (when on), then every conversation, newest first, loading
/// more as it scrolls. Search, folders, starred and places live in the search overlay the header's
/// search button opens, so this list is never filtered in place.
class ConversationsPage extends StatefulWidget {
  const ConversationsPage(
      {super.key,
      this.requestInitialLoad = true,
      this.loadRecaps,
      this.pendingWork,
      this.todayHealth,
      this.onOpenSettings,
      this.onOpenNebula,
      this.nebulaNodeCount});

  /// Production stays true. Widget tests that already call
  /// [ConversationProvider.getInitialConversations] inside `runAsync` pass
  /// false so initState does not queue loopback I/O on the fake-async clock.
  final bool requestInitialLoad;

  /// Injectable for tests and the visual audit; defaults to the recaps endpoint.
  final RecentRecapsLoader? loadRecaps;

  /// Injectable for tests; defaults to [PendingWorkStore.instance].
  final PendingWorkStore? pendingWork;
  final Es100HealthController? todayHealth;
  final VoidCallback? onOpenSettings;
  final ValueChanged<bool>? onOpenNebula;
  final ValueListenable<int?>? nebulaNodeCount;

  @override
  State<ConversationsPage> createState() => _ConversationsPageState();
}

class _ConversationsPageState extends State<ConversationsPage> with AutomaticKeepAliveClientMixin {
  TextEditingController textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<HomeDailyRecapsState> _recapsKey = GlobalKey<HomeDailyRecapsState>();
  String? _loadMoreFilterKey;
  String? _lastLoadMoreRequestKey;
  bool _isBootstrapping = true;
  final _revealedShortRecordingDates = <DateTime>{};

  @override
  bool get wantKeepAlive => true;

  /// Rebuilds Home at local midnight so the pending row moves under the new Today.
  DateTime? _timelineDay;
  String? _focusedRecordingId;
  final Map<String, DailySummary> _dailySummariesByDate = {};
  final Set<String> _generatingSummaryDates = {};
  StreamSubscription<String>? _recapDeletedSub;
  StreamSubscription<DailySummary>? _recapUpdatedSub;
  StreamSubscription<String>? _recapRegenSub;

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> _loadDailySummaries() async {
    try {
      final result = await getDailySummaries(limit: 60, offset: 0);
      if (!mounted || !result.ok) return;
      setState(() {
        _dailySummariesByDate
          ..clear()
          ..addEntries(result.items.map((s) => MapEntry(s.date, s)));
      });
    } catch (_) {
      // Keep existing cached summaries if refresh fails.
    }
  }

  Future<void> _openOrCreateDaySummary(
    BuildContext context,
    DateTime date,
    Es100HealthController? health,
    List<ServerConversation> dayConversations,
  ) async {
    final key = _dateKey(date);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final existing = _dailySummariesByDate[key];
    if (existing != null) {
      final result = await routeToPage(
        context,
        DailySummaryDetailPage(
          summaryId: existing.id,
          summary: existing,
          health: health,
          dayConversations: dayConversations,
        ),
      );
      if (!mounted) return;
      if (result is Map && result['deleted'] == true) {
        setState(() => _dailySummariesByDate.remove(key));
      } else {
        unawaited(_loadDailySummaries());
      }
      return;
    }

    if (_generatingSummaryDates.contains(key)) return;
    setState(() => _generatingSummaryDates.add(key));
    try {
      final result = await const DailySummaryCreationApi().create(key);
      if (!mounted) return;
      switch (result) {
        case ApiSuccess(:final data):
          setState(() {
            _dailySummariesByDate[key] = data;
            _generatingSummaryDates.remove(key);
          });
          final popResult = await routeToPage(
            context,
            DailySummaryDetailPage(
              summaryId: data.id,
              summary: data,
              health: health,
              dayConversations: dayConversations,
            ),
          );
          if (!mounted) return;
          if (popResult is Map && popResult['deleted'] == true) {
            setState(() => _dailySummariesByDate.remove(key));
          } else {
            unawaited(_loadDailySummaries());
          }
        case ApiFailure(:final problem):
          setState(() => _generatingSummaryDates.remove(key));
          final message = switch (problem.statusCode) {
            400 => zh ? '当日暂无可总结的对话' : 'No conversations to summarize for this day.',
            409 => zh ? '全天总结正在生成中，请稍候' : 'Daily summary is already being generated.',
            429 => zh ? '操作太频繁，请稍后再试' : 'Please wait a moment before trying again.',
            _ => zh ? '生成全天总结失败，请重试' : 'Failed to generate daily summary.',
          };
          OmiFeedback.info(context, message);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _generatingSummaryDates.remove(key));
      OmiFeedback.error(context, zh ? '生成全天总结失败，请重试' : 'Failed to generate daily summary.');
    }
  }

  Widget _timelineHeading(
    BuildContext context,
    ConversationProvider provider,
    DateTime day,
    Es100HealthController? health,
  ) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dates = OmiDateFormat.of(context);
    final starred = provider.showStarredOnly;
    final today = DateUtils.isSameDay(day, DateTime.now());
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(OmiSpacing.lg, 14, OmiSpacing.md, 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                today ? (zh ? '今日时间线' : 'Today’s timeline') : dates.date(day),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: HmColors.text,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
          if (_focusedRecordingId != null)
            OmiIconButton(
              icon: const Icon(Icons.location_off_outlined, size: 16),
              color: HmColors.recordingLink,
              label: zh ? '取消定位' : 'Clear focus',
              onPressed: () => setState(() => _focusedRecordingId = null),
            ),
          HomePendingRecordings(
            store: _pendingWork,
            builder: (count) => OmiIconButton(
              key: const ValueKey('today_pending_sync_button'),
              label: '${context.l10n.recordingsToSync} ($count)',
              color: HmColors.recordingLink,
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.sync_rounded, size: 18),
                  Positioned(
                    top: -5,
                    right: -6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                      decoration: BoxDecoration(
                        color: HmColors.recordingLink,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              onPressed: () => _openPendingSync(context),
            ),
          ),
          if (health != null)
            OmiIconButton(
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: context.l10n.filterByDate,
              color: HmColors.textSecondary,
              onPressed: () => _selectTimelineDay(health, day),
            ),
          Semantics(
            toggled: starred,
            child: OmiIconButton(
              key: const ValueKey('today_star_filter'),
              label: starred ? (zh ? '全部记录' : 'All recordings') : (zh ? '仅看星标' : 'Starred only'),
              color: starred ? HmColors.recordingPeak : HmColors.textSecondary,
              icon: Icon(starred ? Icons.star_rounded : Icons.star_border_rounded, size: 19),
              onPressed: provider.toggleStarredFilter,
            ),
          ),
        ],
      ),
    );
  }

  void _openPendingSync(BuildContext context) {
    final sync = context.read<SyncProvider?>();
    final hasLocalPending =
        sync != null && sync.allWals.any((w) => w.syncDisplayState != WalSyncDisplayState.synced);
    if (hasLocalPending) {
      openOfflineSyncDetails(
        context,
        sync,
        multiFileSync: pairedEs100.value != null ? true : null,
        phoneLocal: true,
      );
      return;
    }
    final directory = es100Downloads.value;
    if (directory != null &&
        directory.owner == SharedPreferencesUtil().uid &&
        directory.device == pairedEs100.value &&
        directory.files.isNotEmpty) {
      routeToPage(context, Es100DevicePage(deviceId: directory.device));
      return;
    }
    routeToPage(context, OnTheWayPage(pendingWork: _pendingWork));
  }

  Future<void> _selectTimelineDay(Es100HealthController health, DateTime day) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final earliest = DateTime(today.year, today.month, today.day - 7);
    final provider = context.read<ConversationProvider>();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final dailyCounts = <DateTime, int>{};
      final dailySeconds = <DateTime, int>{};
      final seenEs100Recordings = <String>{};
      for (final c in provider.conversations) {
        if (c.discarded || c.isHiddenFromDefaultList) continue;
        final timing = c.displayTiming(preferEs100Start: true);
        final start = c.es100RecordingStart ?? timing.start;
        final d = DateUtils.dateOnly(start.toLocal());
        final recId = c.es100RecordingId;
        if (recId != null) {
          if (seenEs100Recordings.add(recId)) {
            dailyCounts[d] = (dailyCounts[d] ?? 0) + 1;
          }
        } else {
          dailyCounts[d] = (dailyCounts[d] ?? 0) + 1;
        }
        if (timing.durationSeconds > 0) {
          dailySeconds[d] = (dailySeconds[d] ?? 0) + timing.durationSeconds;
        }
      }
      final selection = await showMemoryCalendarSheet(
        context,
        initialDate: _timelineDay ?? day,
        maxDate: today,
        activeFilterDate: _timelineDay,
        dailyCounts: dailyCounts,
        dailySeconds: dailySeconds,
        hasMoreHistory: provider.hasMoreConversations,
      );
      if (selection == null || !mounted) return;
      if (selection.clearFilter) {
        setState(() => _timelineDay = null);
        health.selectDay(DateTime.now());
        health.ensureDay(today);
        await provider.clearDateFilter();
        return;
      }
      final picked = selection.date;
      if (picked == null) return;
      final selectedDay = DateUtils.dateOnly(picked);
      final isToday = DateUtils.isSameDay(today, selectedDay);
      setState(() => _timelineDay = isToday ? null : selectedDay);
      if (!selectedDay.isBefore(earliest)) {
        health.selectDay(isToday ? DateTime.now() : selectedDay);
        health.ensureDay(selectedDay);
      }
      if (isToday) {
        await provider.clearDateFilter();
      } else {
        await provider.filterConversationsByDateRange(selectedDay, selectedDay);
      }
      return;
    }
    final selected = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: earliest,
      lastDate: today,
    );
    if (selected == null || !mounted) return;
    final selectedDay = DateUtils.dateOnly(selected);
    final isToday = DateUtils.isSameDay(DateTime.now(), selectedDay);
    setState(() => _timelineDay = isToday ? null : selectedDay);
    health.selectDay(isToday ? DateTime.now() : selectedDay);
    health.ensureDay(selectedDay);
    if (isToday) {
      await provider.clearDateFilter();
    } else {
      await provider.filterConversationsByDateRange(selectedDay, selectedDay);
    }
  }

  String _dayCardTitle(BuildContext context, DateTime date, DateTime today, DateTime yesterday) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    if (DateUtils.isSameDay(date, today)) {
      return zh ? '今天 · ${date.month}月${date.day}日' : 'Today · ${OmiDateFormat.of(context).monthDay(date)}';
    }
    if (DateUtils.isSameDay(date, yesterday)) {
      return zh ? '昨天 · ${date.month}月${date.day}日' : 'Yesterday · ${OmiDateFormat.of(context).monthDay(date)}';
    }
    if (zh) {
      const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
      return '${date.month}月${date.day}日 周${weekdays[date.weekday - 1]}';
    }
    return OmiDateFormat.of(context).dayHeader(date);
  }

  List<Widget> _buildIosGroupedDayCards({
    required BuildContext context,
    required List<_ConversationListRow> rows,
    required ConversationProvider convoProvider,
    required Es100HealthController? health,
    required bool showToday,
    required bool onlyStarred,
    required DateTime day,
    required DateTime today,
    required DateTime yesterday,
    required Map<String, int> filling,
    required Map<String, HomeRow> projectedEpisodes,
    required Map<String, List<ServerConversation>> es100ChaptersByPrimary,
    required Map<DateTime, List<TodayHealthEvent>> healthEventsByDay,
  }) {
    final grouped = <DateTime, List<_ConversationListRow>>{};
    final dayOrder = <DateTime>[];
    for (final row in rows) {
      if (row.kind == _ConversationListRowKind.topSpacer || row.kind == _ConversationListRowKind.groupSpacer) {
        continue;
      }
      final key = DateUtils.dateOnly(row.date);
      if (!grouped.containsKey(key)) {
        grouped[key] = <_ConversationListRow>[];
        dayOrder.add(key);
      }
      grouped[key]!.add(row);
    }

    final widgets = <Widget>[];
    for (final date in dayOrder) {
      final dayRows = grouped[date]!;
      final bodyRows = [
        for (final row in dayRows)
          if (row.kind != _ConversationListRowKind.dateHeader) row,
      ];
      final dayConversations = [
        for (final row in bodyRows)
          if (row.kind == _ConversationListRowKind.conversation && row.conversation != null) row.conversation!,
      ];
      final hasSummarizedConversation = dayConversations.any((c) => c.structured.overview.trim().isNotEmpty);
      final dateKey = _dateKey(date);
      final daySummary = _dailySummariesByDate[dateKey];
      final isGeneratingSummary = _generatingSummaryDates.contains(dateKey);
      final zh = Localizations.localeOf(context).languageCode == 'zh';

      final children = <Widget>[];
      for (var i = 0; i < bodyRows.length; i++) {
        final row = bodyRows[i];
        Widget? child;
        switch (row.kind) {
          case _ConversationListRowKind.topSpacer:
          case _ConversationListRowKind.groupSpacer:
          case _ConversationListRowKind.dateHeader:
            break;
          case _ConversationListRowKind.noiseFold:
            child = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: NoiseFoldLine(
                key: ValueKey('noise_fold_${row.date.toIso8601String()}'),
                count: row.conversationIndex,
                revealed: convoProvider.revealedNoiseDates.contains(row.date),
                onTap: () => convoProvider.toggleFoldedNoise(row.date),
              ),
            );
          case _ConversationListRowKind.shortRecordingFold:
            child = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: NoiseFoldLine(
                key: ValueKey(('short_recordings', row.date)),
                count: row.conversationIndex,
                shortRecordings: true,
                revealed: _revealedShortRecordingDates.contains(row.date),
                onTap: () => setState(() {
                  if (!_revealedShortRecordingDates.remove(row.date)) {
                    _revealedShortRecordingDates.add(row.date);
                  }
                }),
              ),
            );
          case _ConversationListRowKind.liveEpisode:
            child = const Padding(
              key: ValueKey('live_episode'),
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: LiveEpisodeRow(),
            );
          case _ConversationListRowKind.processing:
            final conversation = row.conversation!;
            child = Padding(
              key: ValueKey('processing_${conversation.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: ProcessingConversationRow(conversation: conversation, onTimeline: true),
            );
          case _ConversationListRowKind.conversation:
            final lockedRun = _lockedRunAt(bodyRows, i);
            if (lockedRun != null) {
              if (lockedRun.isEmpty) continue;
              child = LockedConversationRun(
                key: ValueKey('locked_run_${row.conversation!.id}'),
                conversations: lockedRun,
                date: row.date,
              );
            } else {
              final chapters = es100ChaptersByPrimary[row.conversation!.id];
              child = ConversationListItem(
                key: ValueKey(row.conversation!.id),
                conversation: row.conversation!,
                conversationIdx: row.conversationIndex,
                date: row.date,
                fillingSeconds: filling[row.conversation!.id],
                homeEpisode: projectedEpisodes[row.conversation!.id]?.episode,
                showSummary: true,
                groupedInDayCard: true,
                es100Chapters: chapters ?? const [],
                health: health,
                isFocused: _focusedRecordingId == row.conversation!.id,
              );
            }
          case _ConversationListRowKind.recording:
            final recording = row.recording!;
            child = Padding(
              key: ValueKey('rec_${recording.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: RecordingListItem(recording: recording, todayTimeline: true),
            );
          case _ConversationListRowKind.health:
            final event = healthEventsByDay[row.date]![row.conversationIndex];
            child = Padding(
              key: ValueKey(('health', row.date, event.page)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: TodayHealthEventTile(health: health!, day: row.date, event: event),
            );
        }
        if (child == null) continue;
        if (children.isNotEmpty) {
          children.add(
            Divider(
              height: 1,
              thickness: 0.5,
              indent: 16,
              endIndent: 16,
              color: HmColors.divider,
            ),
          );
        }
        children.add(child);
      }

      Widget? dayCard;
      if (children.isNotEmpty) {
        dayCard = HmCard(
          key: ValueKey('day_card_${date.toIso8601String()}'),
          corners: HmCard.radiusHero,
          color: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
          padding: EdgeInsets.zero,
          margin: const EdgeInsets.fromLTRB(OmiSpacing.md, 6, OmiSpacing.md, 10),
          child: ClipRRect(
            borderRadius: HmCard.radiusHero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            _dayCardTitle(context, date, today, yesterday),
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: HmColors.text,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                      ),
                      if (!onlyStarred && daySummary == null && hasSummarizedConversation) ...[
                        DaySummaryHeaderAction(
                          key: ValueKey('day_summary_header_action_$dateKey'),
                          generating: isGeneratingSummary,
                          onTap: () => _openOrCreateDaySummary(context, date, health, dayConversations),
                        ),
                        if (dayConversations.isNotEmpty) const SizedBox(width: 6),
                      ],
                      if (dayConversations.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: HmColors.accent.withValues(alpha: HmColors.isDark ? 0.22 : 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            zh ? '${dayConversations.length} 条记忆' : '${dayConversations.length} memories',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: HmColors.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 0.5,
                  indent: 16,
                  endIndent: 16,
                  color: HmColors.divider,
                ),
                if (!onlyStarred && daySummary != null) ...[
                  DayFullSummaryRow(
                    key: ValueKey('day_summary_row_$dateKey'),
                    summary: daySummary,
                    generating: isGeneratingSummary || isRecapRegenerating(daySummary.id),
                    onTap: () => _openOrCreateDaySummary(context, date, health, dayConversations),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 16,
                    endIndent: 16,
                    color: HmColors.divider,
                  ),
                ],
                ...children,
              ],
            ),
          ),
        );
        if (showToday && !onlyStarred && health != null && date != day && health.needsDay(date)) {
          dayCard = VisibilityDetector(
            key: ValueKey(('health_day', date)),
            onVisibilityChanged: (info) {
              if (mounted && info.visibleFraction > 0) health.ensureDay(date);
            },
            child: dayCard,
          );
        }
      }

      if (showToday && date == day) {
        widgets.add(_timelineHeading(context, convoProvider, day, health));
        if (dayCard != null) widgets.add(dayCard);
      } else if (dayCard != null) {
        widgets.add(dayCard);
      }
    }
    return widgets;
  }

  Timer? _dayTimer;

  void _scheduleDayRollover() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _dayTimer = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      widget.todayHealth?.ensureDay(DateTime.now());
      setState(() {});
      _scheduleDayRollover();
    });
  }

  PendingWorkStore get _pendingWork => widget.pendingWork ?? PendingWorkStore.instance;

  void _onPendingWorkChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    HomeDailyRecapsSetting.reload();
    _recapDeletedSub = recapDeletions.listen((deletedId) {
      if (!mounted) return;
      final removedKeys = _dailySummariesByDate.entries
          .where((e) => e.value.id == deletedId)
          .map((e) => e.key)
          .toList();
      if (removedKeys.isNotEmpty) {
        setState(() {
          for (final k in removedKeys) {
            _dailySummariesByDate.remove(k);
          }
        });
      }
    });
    _recapUpdatedSub = recapUpdates.listen((updated) {
      if (!mounted) return;
      setState(() => _dailySummariesByDate[updated.date] = updated);
    });
    _recapRegenSub = recapRegeneratingChanges.listen((_) {
      if (mounted) setState(() {});
    });
    _scheduleDayRollover();
    _pendingWork.addListener(_onPendingWorkChanged);
    unawaited(_pendingWork.refresh());
    _scheduleDeferred(_loadDailySummaries);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // The episodes capability (and any live episode) decides how the live capture reads on Home.
      final episodes = context.read<EpisodeProvider?>();
      if (episodes != null) unawaited(episodes.refreshLive());
      final conversationProvider = context.read<ConversationProvider>();
      episodes?.observeHomeConversations(conversationProvider);
      try {
        if (widget.requestInitialLoad && conversationProvider.conversations.isEmpty) {
          await conversationProvider.getInitialConversations();
        } else if (widget.requestInitialLoad) {
          // Still check for daily summaries even if conversations are cached
          _scheduleDeferred(conversationProvider.checkHasDailySummaries);
        }
      } finally {
        if (mounted) setState(() => _isBootstrapping = false);
      }

      if (!mounted) return;

      // Keep filesystem scanning off the first navigation/scroll frame.
      _scheduleDeferred(context.read<LocalRecordingsProvider>().refresh);
    });
  }

  /// Deferred work still waiting to start; cancelled on dispose so Home leaves no timer behind.
  final List<Timer> _deferred = [];

  void _scheduleDeferred(Future<void> Function() operation) {
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 200), () async {
      _deferred.remove(timer);
      if (!mounted) return;
      try {
        await operation();
      } catch (error, stackTrace) {
        Logger.error('Deferred conversations-page work failed: $error\n$stackTrace');
      }
    });
    _deferred.add(timer);
  }

  bool _requestMoreIfNeeded(ConversationProvider provider) {
    if (provider.isLoadingConversations) return false;

    final filterKey = conversationLoadMoreFilterKey(
      query: provider.previousQuery,
      folderId: provider.selectedFolderId,
      speakerId: provider.selectedSpeakerId,
      startDate: provider.selectedStartDate,
      endDate: provider.selectedEndDate,
      starredOnly: provider.showStarredOnly,
      discarded: provider.showDiscardedConversations,
      shortOnly: provider.showShortConversations,
      shortThreshold: provider.shortConversationThreshold,
    );
    if (_loadMoreFilterKey != filterKey) {
      _loadMoreFilterKey = filterKey;
      _lastLoadMoreRequestKey = null;
    }

    final String pageOrCount;
    final isSearch = provider.previousQuery.isNotEmpty || provider.selectedSpeakerId != null;
    if (isSearch) {
      if (provider.totalSearchPages <= provider.currentSearchPage) return false;
      pageOrCount = 'page:${provider.currentSearchPage}';
    } else {
      if (!provider.hasMoreConversations) return false;
      pageOrCount = 'offset:${provider.conversationServerOffset}';
    }

    final requestKey = '$filterKey|$pageOrCount';
    if (_lastLoadMoreRequestKey == requestKey) return false;
    _lastLoadMoreRequestKey = requestKey;

    if (isSearch) {
      unawaited(provider.searchMoreConversations());
    } else {
      unawaited(
        provider.getMoreConversationsFromServer().then((succeeded) {
          if (mounted &&
              shouldReleaseConversationLoadMoreLatch(
                currentRequestKey: _lastLoadMoreRequestKey,
                requestKey: requestKey,
                succeeded: succeeded,
              )) {
            // A failed page fetch leaves the server cursor unchanged; release
            // the latch so the next scroll can retry the same offset.
            _lastLoadMoreRequestKey = null;
          }
        }),
      );
    }
    return true;
  }

  void scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(0.0, duration: const Duration(milliseconds: 500), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _recapDeletedSub?.cancel();
    _recapUpdatedSub?.cancel();
    _recapRegenSub?.cancel();
    _pendingWork.removeListener(_onPendingWorkChanged);
    _dayTimer?.cancel();
    for (final timer in _deferred) {
      timer.cancel();
    }
    _scrollController.dispose();
    super.dispose();
  }

  /// One day's skeleton. Without [showHeader] it continues a day already headed above it.
  Widget _buildConversationShimmer({bool showHeader = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader) ...[
            // Date header shimmer
            ShimmerWithTimeout(
              baseColor: OmiColors.surface1,
              highlightColor: OmiColors.surface3,
              child: Container(
                width: 100,
                height: 16,
                decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.smAll),
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Conversation items shimmer
          ...List.generate(
            3,
            (index) => Padding(
              padding: const EdgeInsets.only(bottom: 16.0),
              child: ShimmerWithTimeout(
                baseColor: OmiColors.surface1,
                highlightColor: OmiColors.surface3,
                child: Container(
                  height: 80,
                  decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.mdAll),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _nonDiscardedConversationCount(ConversationProvider provider) {
    return provider.conversations.where((c) => !c.discarded).length;
  }

  // True when any conversation filter is active. When filters are on, the
  // `conversations` list reflects filtered server results (e.g. an empty list
  // when "Starred" + a folder yield no matches). Without this, the title and
  // folder-tab chips would hide on empty filtered results, leaving no way to
  // clear filters short of restarting the app.
  bool _hasActiveFilter(ConversationProvider provider) {
    return provider.showStarredOnly || provider.selectedFolderId != null || provider.selectedStartDate != null;
  }

  Widget _buildLoadingShimmer() {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => _buildConversationShimmer(showHeader: true),
        childCount: 3, // Show 3 shimmer conversation groups
      ),
    );
  }

  Widget _buildLoadMoreShimmer() {
    return Padding(
      padding: const EdgeInsets.only(top: 16.0),
      child: ShimmerWithTimeout(
        baseColor: OmiColors.surface1,
        highlightColor: OmiColors.surface3,
        child: Container(
          height: 60,
          margin: const EdgeInsets.symmetric(horizontal: 16.0),
          decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.mdAll),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Logger.debug('building conversations page');
    super.build(context);
    final health = widget.todayHealth;
    if (health == null) return _buildList(context);
    return ListenableBuilder(
      listenable: health,
      builder: (context, _) => _buildList(context, health: health),
    );
  }

  Widget _buildList(BuildContext context, {Es100HealthController? health}) {
    // Episodes on: a streaming capture is the live episode's row in Today, not a card above the recaps.
    final episodes = context.watch<EpisodeProvider?>();
    final episodesOn = episodes?.enabled == true;
    final streaming = context.select<CaptureProvider, bool>((c) => EpisodePresentation.streamingSource(c) != null);
    final episodeLive = episodesOn && streaming;
    final filling = episodesOn ? fillingSeconds(_pendingWork.pending) : const <String, int>{};
    return Selector2<ConversationProvider, LocalRecordingsProvider, _ConversationPageSnapshot>(
      selector: (_, conversationProvider, recordingsProvider) =>
          _conversationPageSnapshot(conversationProvider, recordingsProvider),
      builder: (context, snapshot, child) {
        final convoProvider = context.read<ConversationProvider>();
        final hiddenByLive = episodeLive ? hiddenLiveConversations(episodes!.liveConversationIds) : const <String>{};
        // Unsynced local recordings (batch/offline mode) shown inline with conversations,
        // grouped into the same date buckets. Only in the default view (no search/folder/
        // starred/daily-summaries filter).
        final bool showRecordings = convoProvider.previousQuery.isEmpty &&
            convoProvider.selectedFolderId == null &&
            !convoProvider.showStarredOnly;
        final recordingsByDate = <DateTime, List<LocalRecording>>{};
        if (showRecordings) {
          // Batch/offline-mode recordings captured locally — a separate subsystem
          // from device offline-sync (which lives on the Sync page).
          for (final rec in snapshot.recordings) {
            final dt = DateTime.fromMillisecondsSinceEpoch(rec.timerStart * 1000);
            final day = DateTime(dt.year, dt.month, dt.day);
            (recordingsByDate[day] ??= <LocalRecording>[]).add(rec);
          }
        }
        final bool hasRecordings = recordingsByDate.isNotEmpty;
        final apiPhase = snapshot.apiViewPhase;
        final bool showTypedStatus = apiPhase == ApiViewPhase.error ||
            apiPhase == ApiViewPhase.locked ||
            apiPhase == ApiViewPhase.terminal ||
            apiPhase == ApiViewPhase.authenticationRequired ||
            apiPhase == ApiViewPhase.empty;
        final bool isWaitingForInitialData = _isBootstrapping && snapshot.conversations.isEmpty && !hasRecordings;
        final bool isShowingConversationSkeleton = isWaitingForInitialData ||
            convoProvider.isLoadingConversations ||
            convoProvider.isFetchingConversations ||
            convoProvider.isAwaitingInitialFetchRetry;
        var conversationsByDate = hiddenByLive.isEmpty
            ? convoProvider.groupedConversations
            : {
                for (final entry in convoProvider.groupedConversations.entries)
                  entry.key: [
                    for (final c in entry.value)
                      if (!hiddenByLive.contains(c.id)) c
                  ]
              };
        if (health != null && !convoProvider.hasActiveSearch) {
          final byOccurrence = <DateTime, List<ServerConversation>>{};
          for (final conversation in conversationsByDate.values.expand((group) => group)) {
            final date = DateUtils.dateOnly(conversation.occurredAt.toLocal());
            (byOccurrence[date] ??= []).add(conversation);
          }
          conversationsByDate = byOccurrence;
        }
        final today = DateUtils.dateOnly(DateTime.now());
        final yesterday = DateTime(today.year, today.month, today.day - 1);
        final timelineFilterMatches = _timelineDay != null &&
            DateUtils.isSameDay(convoProvider.selectedStartDate, _timelineDay) &&
            DateUtils.isSameDay(convoProvider.selectedEndDate ?? convoProvider.selectedStartDate, _timelineDay);
        final day = timelineFilterMatches ? _timelineDay! : today;
        final showToday = health != null &&
            !convoProvider.hasActiveSearch &&
            convoProvider.selectedFolderId == null &&
            (convoProvider.selectedStartDate == null || timelineFilterMatches) &&
            !convoProvider.isSelectionModeActive &&
            !convoProvider.showDiscardedConversations;
        final onlyStarred = showToday && snapshot.showStarredOnly;
        final useTimelineLayout = widget.todayHealth != null;
        final groupEs100 = showToday && !onlyStarred;
        // A timeline episode can collapse several conversations into a single row.
        // Keep each visible conversation on the health timeline at its own time.
        final chartConversations = conversationsByDate[day] ?? const <ServerConversation>[];
        final projectedEpisodes = <String, HomeRow>{};
        final projectedMemberIds = <String>{};
        final projectedProcessingIds = <String>{};
        if (episodesOn && showRecordings && !convoProvider.isSelectionModeActive) {
          final today = DateTime.now();
          final days = conversationsByDate.keys;
          final from = days.isEmpty
              ? DateTime(today.year, today.month, today.day - 7)
              : days.reduce((a, b) => a.isBefore(b) ? a : b);
          final to = DateTime(today.year, today.month, today.day + 1);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(episodes!.refreshHome(from, to));
          });
          final es100Ids = <String>{
            if (groupEs100)
              for (final conversation in snapshot.conversations.followedBy(snapshot.processingConversations))
                if (conversation.es100RecordingId != null) conversation.id,
          };
          final projected = buildHomeRows(
            [for (final list in conversationsByDate.values) ...list],
            [
              for (final episode in episodes!.homeEpisodes)
                if (!episode.conversationIds.any(es100Ids.contains)) episode,
            ],
            enabled: true,
            liveConversationIds: hiddenByLive,
            deletedIds: {...convoProvider.memoriesToDelete.keys, ...episodes.hiddenHomeMembers},
            knownConversations: snapshot.conversations,
            processingConversations: snapshot.processingConversations,
          );
          conversationsByDate = {};
          for (final row in projected) {
            final date = health == null ? row.day : DateUtils.dateOnly(row.conversation.occurredAt.toLocal());
            (conversationsByDate[date] ??= []).add(row.conversation);
            projectedMemberIds.addAll(row.episodeConversationIds);
            if (row.isProcessing) projectedProcessingIds.add(row.conversation.id);
            if (row.episode != null) projectedEpisodes[row.conversation.id] = row;
          }
        }
        final unprojectedProcessing = [
          if (showRecordings && !convoProvider.isSelectionModeActive)
            for (final conversation in snapshot.processingConversations)
              if ((!onlyStarred || conversation.starred) && !projectedMemberIds.contains(conversation.id)) conversation,
        ];
        var visibleConversationsByDate = episodesOn && showRecordings && !convoProvider.isSelectionModeActive
            ? _withoutBackground(conversationsByDate, keepEs100Recordings: groupEs100)
            : conversationsByDate;
        final processingIds = {...projectedProcessingIds};
        if (showToday) {
          final visibleIds = visibleConversationsByDate.values.expand((group) => group).map((c) => c.id).toSet();
          for (final conversation in unprojectedProcessing) {
            final date = DateUtils.dateOnly(conversation.occurredAt.toLocal());
            if (_timelineDay != null && date != day) continue;
            if (visibleIds.add(conversation.id)) {
              processingIds.add(conversation.id);
              visibleConversationsByDate[date] = [...?visibleConversationsByDate[date], conversation];
            }
          }
        }
        final es100ChaptersByPrimary = <String, List<ServerConversation>>{};
        if (groupEs100) {
          final recordings = <String, List<ServerConversation>>{};
          for (final conversation in visibleConversationsByDate.values.expand((rows) => rows)) {
            final id = conversation.es100RecordingId;
            if (id == null || conversation.isLocked || conversation.isHiddenFromDefaultList) continue;
            (recordings[id] ??= []).add(conversation);
          }
          final hiddenChapters = <String>{};
          for (final chapters in recordings.values) {
            if (chapters.length < 2) continue;
            chapters.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
            final primary = chapters.firstWhere(
              (conversation) => !processingIds.contains(conversation.id),
              orElse: () => chapters.first,
            );
            es100ChaptersByPrimary[primary.id] = chapters;
            hiddenChapters.addAll(chapters.where((chapter) => chapter.id != primary.id).map((chapter) => chapter.id));
          }
          final byRecordingStart = <DateTime, List<ServerConversation>>{};
          for (final entry in visibleConversationsByDate.entries) {
            for (final conversation in entry.value) {
              if (hiddenChapters.contains(conversation.id)) continue;
              final start = conversation.es100RecordingStart;
              final date = start == null ? entry.key : DateUtils.dateOnly(start.toLocal());
              (byRecordingStart[date] ??= []).add(conversation);
            }
          }
          visibleConversationsByDate = byRecordingStart;
        }
        final timelineDays = {
          day,
          if (_timelineDay == null) ...[yesterday, ...visibleConversationsByDate.keys, ...recordingsByDate.keys],
        };
        const healthEventsByDay = <DateTime, List<TodayHealthEvent>>{};
        if (showToday && !onlyStarred && timelineDays.contains(yesterday) && health.needsDay(yesterday)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) health.ensureDay(yesterday);
          });
        }
        final mergedDates = <DateTime>{
          if (showToday && _timelineDay != null)
            day
          else ...[
            ...visibleConversationsByDate.keys,
            ...recordingsByDate.keys,
          ],
        }.toList()
          ..sort((a, b) => b.compareTo(a));
        final folding = showRecordings &&
            !convoProvider.hasActiveSearch &&
            convoProvider.selectedFolderId == null &&
            !snapshot.showStarredOnly &&
            !convoProvider.isSelectionModeActive &&
            !convoProvider.showDiscardedConversations;
        final builtRows = _buildConversationListRows(
          dates: mergedDates,
          conversationsByDate: visibleConversationsByDate,
          recordingsByDate: onlyStarred ? const {} : recordingsByDate,
          processingIds: processingIds,
          // Only the plain default view folds: a search, folder, selection or "show discarded"
          // list shows exactly what it matched.
          foldedNoiseCounts: folding ? convoProvider.foldedNoiseCounts : const {},
          foldedNoiseByDate: folding ? convoProvider.foldedNoiseByDate : const {},
          revealedNoiseDates: folding ? convoProvider.revealedNoiseDates : const {},
          revealedShortRecordingDates: _revealedShortRecordingDates,
          healthEventsByDay: healthEventsByDay,
          useEs100RecordingStart: groupEs100,
        );
        final showLiveInTimeline = episodeLive && !onlyStarred && (!showToday || _timelineDay == null || day == today);
        final withLive =
            showLiveInTimeline ? _withTodayRow(builtRows, today, _ConversationListRowKind.liveEpisode) : builtRows;
        // Only the default view: a search or folder shows what it matched.
        final conversationRows = showToday ? withLive : _withProcessingRows(withLive, unprojectedProcessing, today);
        final hasProcessingConversations = showToday
            ? conversationRows.any((row) => row.kind == _ConversationListRowKind.processing)
            : snapshot.processingConversations.isNotEmpty;

        return RefreshIndicator(
          onRefresh: () async {
            HapticFeedback.mediumImpact();
            _lastLoadMoreRequestKey = null;
            unawaited(_pendingWork.refresh());
            episodes?.invalidateHome();
            if (context.read<EpisodeProvider?>() case final episodes?) unawaited(episodes.refreshLive());
            Provider.of<CaptureProvider>(context, listen: false).refreshInProgressConversations();
            await Future.wait([
              convoProvider.getInitialConversations(),
              Provider.of<LocalRecordingsProvider>(context, listen: false).refresh(),
              _loadDailySummaries(),
              if (showToday) health.refreshDay(day),
              if (_recapsKey.currentState != null) _recapsKey.currentState!.refresh(),
              // Review's entry hides when caught up; a pull is how a hidden one comes back.
              if (Provider.of<ReviewProvider?>(context, listen: false) case final review?
                  when review.availability != ReviewAvailability.off)
                review.load(),
            ]);
          },
          color: OmiColors.onAccent,
          backgroundColor: OmiColors.accent,
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (showToday && !onlyStarred)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
                    child: Column(
                      children: [
                        TodayHealthOverview(
                          health: health,
                          day: day,
                          conversations: chartConversations,
                          onOpenSettings: widget.onOpenSettings,
                          focusedRecordingId: _focusedRecordingId,
                          onFocusRecording: (id) => setState(() => _focusedRecordingId = id),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: _TodayShortcut(
                                title: context.l10n.memoryConstellation,
                                nodeCount: widget.nebulaNodeCount,
                                action: Localizations.localeOf(context).languageCode == 'zh'
                                    ? '探索关联灵感'
                                    : 'Explore connections',
                                onTap: () {
                                  if (widget.onOpenNebula case final open?) {
                                    open(false);
                                  } else {
                                    routeToPage(context,
                                        const MemoryGraphPage(constellation: true));
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _TodayShortcut(
                                title: 'LLM Wiki',
                                action:
                                    Localizations.localeOf(context).languageCode == 'zh' ? '个人知识库' : 'Personal Wiki',
                                onTap: () {
                                  if (widget.onOpenNebula case final open?) {
                                    open(true);
                                  } else {
                                    routeToPage(context, const WikiLibraryPage());
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              // The live capture row: recording, a call, or a conversation being captured. With episodes
              // on, a streaming capture is the live episode row in Today instead.
              SliverToBoxAdapter(
                child: ConversationCaptureWidget(showsCall: true, deferStreamingToEpisode: episodeLive),
              ),
              const SliverToBoxAdapter(child: CaptureContinuityDogfoodBanner()),
              const SliverToBoxAdapter(child: SpeechProfileCardWidget()),
              const SliverToBoxAdapter(child: UpdateFirmwareCardWidget()),
              // Review absorbs the voice prompts; the old card shows only while Review is off.
              const SliverToBoxAdapter(child: ReviewEntryCard()),
              // Opt-in from Developer Settings. Hidden, the row is not mounted, so nothing is fetched.
              SliverToBoxAdapter(
                child: ValueListenableBuilder<bool>(
                  valueListenable: HomeDailyRecapsSetting.listenable,
                  builder: (context, shown, _) => !shown
                      ? const SizedBox.shrink()
                      : widget.loadRecaps == null
                          ? HomeDailyRecaps(key: _recapsKey)
                          : HomeDailyRecaps(key: _recapsKey, load: widget.loadRecaps!),
                ),
              ),
              if (!showToday) SliverToBoxAdapter(child: HomePendingRecordings(store: _pendingWork)),
              const SliverToBoxAdapter(child: OnDeviceQueueBanner()),
              const SliverToBoxAdapter(child: HeldAudioHomeSection()),
              const SliverToBoxAdapter(child: YearlySwitchHomeRow()),
              // With no list yet, the live episode opens Today itself.
              if (showLiveInTimeline && builtRows.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DateListItem(date: DateUtils.dateOnly(DateTime.now()), isFirst: true),
                        const LiveEpisodeRow(),
                      ],
                    ),
                  ),
                ),
              // Typed HTTP status precedes empty/loading/hero so an outage is
              // never the new-account empty state. Unset (data) keeps production.
              if (showTypedStatus &&
                  conversationsByDate.values.every((list) => list.isEmpty) &&
                  snapshot.conversations.isEmpty &&
                  !hasProcessingConversations &&
                  !hasRecordings &&
                  !_hasActiveFilter(convoProvider))
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: ConversationApiStatus(provider: convoProvider)),
                )
              else if (!onlyStarred &&
                  _nonDiscardedConversationCount(convoProvider) == 0 &&
                  conversationsByDate.values.every((list) => list.isEmpty) &&
                  !hasProcessingConversations &&
                  !hasRecordings &&
                  !isShowingConversationSkeleton &&
                  !_hasActiveFilter(convoProvider))
                // Friendly hero for brand-new users with zero conversations —
                // matches the polished Tasks empty state.
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Column(
                    children: [
                      if (showToday) _timelineHeading(context, convoProvider, day, health),
                      Expanded(
                        child: Center(
                          child: NoConversationsHero(
                            message: switch (snapshot.homeEmptyExplanation) {
                              HomeEmptyExplanation.tooShort => context.l10n.tooShortDesc,
                              HomeEmptyExplanation.discardedOnly => context.l10n.discardedOnlyRecording,
                              HomeEmptyExplanation.none => null,
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (!onlyStarred &&
                  conversationsByDate.values.every((list) => list.isEmpty) &&
                  !hasRecordings &&
                  !hasProcessingConversations &&
                  !isShowingConversationSkeleton)
                SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 32.0),
                      child: EmptyConversationsWidget(
                        isStarredFilterActive: convoProvider.showStarredOnly,
                        dateFilterLabel: convoProvider.selectedStartDate == null
                            ? null
                            : _conversationDateRangeLabel(
                                context,
                                convoProvider.selectedStartDate!,
                                convoProvider.selectedEndDate,
                              ),
                      ),
                    ),
                  ),
                )
              else if (!onlyStarred &&
                  conversationsByDate.values.every((list) => list.isEmpty) &&
                  !hasRecordings &&
                  !hasProcessingConversations &&
                  isShowingConversationSkeleton)
                _buildLoadingShimmer()
              else ...[
                if (showToday &&
                    !conversationRows.any((row) => row.kind == _ConversationListRowKind.dateHeader && row.date == day))
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        _timelineHeading(context, convoProvider, day, health),
                        if (isShowingConversationSkeleton)
                          const OmiSpinner()
                        else if (showTypedStatus && apiPhase != ApiViewPhase.empty)
                          ConversationApiStatus(provider: convoProvider)
                        else if (defaultTargetPlatform == TargetPlatform.iOS && !onlyStarred)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(OmiSpacing.md, 4, OmiSpacing.md, 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: HmColors.isDark ? HmColors.card : HmColors.glass,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: HmColors.glassBorder, width: 1),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.mic_none_rounded, size: 15, color: HmColors.textTertiary),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      context.l10n.noConversationsOnDate(OmiDateFormat.of(context).dayHeader(day)),
                                      style: HmType.caption.copyWith(fontSize: 13, color: HmColors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          EmptyConversationsWidget(isStarredFilterActive: onlyStarred),
                      ],
                    ),
                  ),
                if (defaultTargetPlatform == TargetPlatform.iOS && useTimelineLayout)
                  SliverList(
                    delegate: (() {
                      final dayCards = _buildIosGroupedDayCards(
                        context: context,
                        rows: conversationRows,
                        convoProvider: convoProvider,
                        health: health,
                        showToday: showToday,
                        onlyStarred: onlyStarred,
                        day: day,
                        today: today,
                        yesterday: yesterday,
                        filling: filling,
                        projectedEpisodes: projectedEpisodes,
                        es100ChaptersByPrimary: es100ChaptersByPrimary,
                        healthEventsByDay: healthEventsByDay,
                      );
                      return SliverChildBuilderDelegate(
                        childCount: dayCards.length + 1,
                        (context, index) {
                          if (index == dayCards.length) {
                            if (convoProvider.isLoadingConversations) {
                              return _buildLoadMoreShimmer();
                            }
                            return VisibilityDetector(
                              key: const Key('conversations-key'),
                              onVisibilityChanged: (visibilityInfo) {
                                if (visibilityInfo.visibleFraction > 0) {
                                  _requestMoreIfNeeded(context.read<ConversationProvider>());
                                }
                              },
                              child: const SizedBox(height: 20, width: double.maxFinite),
                            );
                          }
                          return dayCards[index];
                        },
                      );
                    })(),
                  )
                else
                  SliverList(
                  delegate: SliverChildBuilderDelegate(childCount: conversationRows.length + 1, (context, index) {
                    if (index == conversationRows.length) {
                      Logger.debug('loading more conversations');
                      if (convoProvider.isLoadingConversations) {
                        return _buildLoadMoreShimmer();
                      }
                      // widget.loadMoreMemories(); // CALL this only when visible
                      return VisibilityDetector(
                        key: const Key('conversations-key'),
                        onVisibilityChanged: (visibilityInfo) {
                          if (visibilityInfo.visibleFraction > 0) {
                            _requestMoreIfNeeded(context.read<ConversationProvider>());
                          }
                        },
                        child: const SizedBox(height: 20, width: double.maxFinite),
                      );
                    }

                    final row = conversationRows[index];
                    switch (row.kind) {
                      case _ConversationListRowKind.topSpacer:
                        return const SizedBox(height: 10);
                      case _ConversationListRowKind.noiseFold:
                        return NoiseFoldLine(
                          key: ValueKey('noise_fold_${row.date.toIso8601String()}'),
                          count: row.conversationIndex,
                          revealed: convoProvider.revealedNoiseDates.contains(row.date),
                          onTap: () => convoProvider.toggleFoldedNoise(row.date),
                        );
                      case _ConversationListRowKind.shortRecordingFold:
                        return NoiseFoldLine(
                          key: ValueKey(('short_recordings', row.date)),
                          count: row.conversationIndex,
                          shortRecordings: true,
                          revealed: _revealedShortRecordingDates.contains(row.date),
                          onTap: () => setState(() {
                            if (!_revealedShortRecordingDates.remove(row.date)) {
                              _revealedShortRecordingDates.add(row.date);
                            }
                          }),
                        );
                      case _ConversationListRowKind.dateHeader:
                        if (showToday && row.date == day) {
                          return _timelineHeading(context, convoProvider, day, health);
                        }
                        if (showToday && row.date == yesterday) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 16, 4),
                            child: Semantics(
                              header: true,
                              child: Text(
                                '${context.l10n.yesterday} · ${OmiDateFormat.of(context).date(yesterday)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: HmColors.textSecondary,
                                ),
                              ),
                            ),
                          );
                        }
                        final header = DateListItem(
                          key: ValueKey('date_${row.date.toIso8601String()}'),
                          date: row.date,
                          isFirst: row.isFirst,
                        );
                        if (!showToday || onlyStarred || !health.needsDay(row.date)) return header;
                        return VisibilityDetector(
                          key: ValueKey(('health_day', row.date)),
                          onVisibilityChanged: (info) {
                            if (mounted && info.visibleFraction > 0) health.ensureDay(row.date);
                          },
                          child: header,
                        );
                      case _ConversationListRowKind.liveEpisode:
                        return Column(
                          key: const ValueKey('live_episode'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (row.isFirst) DateListItem(date: row.date, isFirst: true),
                            const LiveEpisodeRow(),
                          ],
                        );
                      case _ConversationListRowKind.processing:
                        final conversation = row.conversation!;
                        final processing =
                            ProcessingConversationRow(conversation: conversation, onTimeline: useTimelineLayout);
                        return Column(
                          key: ValueKey('processing_${conversation.id}'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (row.isFirst) DateListItem(date: row.date, isFirst: true),
                            if (useTimelineLayout)
                              TodayTimelineRow(
                                time: conversation.es100RecordingStart ?? conversation.occurredAt,
                                child: processing,
                              )
                            else
                              processing,
                          ],
                        );
                      case _ConversationListRowKind.conversation:
                        // Consecutive locked rows share one frosted card and one upgrade action;
                        // the run's first row draws it and the rest of the run draws nothing.
                        final lockedRun = _lockedRunAt(conversationRows, index);
                        if (lockedRun != null) {
                          if (lockedRun.isEmpty) return const SizedBox.shrink();
                          return LockedConversationRun(
                            key: ValueKey('locked_run_${row.conversation!.id}'),
                            conversations: lockedRun,
                            date: row.date,
                          );
                        }
                        final chapters = es100ChaptersByPrimary[row.conversation!.id];
                        final item = ConversationListItem(
                          key: ValueKey(row.conversation!.id),
                          conversation: row.conversation!,
                          conversationIdx: row.conversationIndex,
                          date: row.date,
                          fillingSeconds: filling[row.conversation!.id],
                          homeEpisode: projectedEpisodes[row.conversation!.id]?.episode,
                          showSummary: useTimelineLayout,
                          es100Chapters: chapters ?? const [],
                          health: health,
                          isFocused: _focusedRecordingId == row.conversation!.id,
                        );
                        return useTimelineLayout
                            ? TodayTimelineRow(
                                key: ValueKey(('timeline', row.conversation!.id)),
                                time: row.conversation!.es100RecordingStart ??
                                    chapters?.first.occurredAt ??
                                    row.conversation!.occurredAt,
                                child: item,
                              )
                            : item;
                      case _ConversationListRowKind.recording:
                        final recording = row.recording!;
                        final item = RecordingListItem(
                          key: ValueKey('rec_${recording.id}'),
                          recording: recording,
                          todayTimeline: useTimelineLayout,
                        );
                        return useTimelineLayout
                            ? TodayTimelineRow(
                                key: ValueKey(('timeline_recording', recording.id)),
                                time: recording.startedAt,
                                child: item,
                              )
                            : item;
                      case _ConversationListRowKind.health:
                        final event = healthEventsByDay[row.date]![row.conversationIndex];
                        return TodayTimelineRow(
                          key: ValueKey(('health', row.date, event.page)),
                          time: event.time,
                          child: TodayHealthEventTile(health: health!, day: row.date, event: event),
                        );
                      case _ConversationListRowKind.groupSpacer:
                        return const SizedBox(height: 10);
                    }
                  }),
                ),
              ],
              // Clears the floating chat bar, or the taller merge action bar that replaces it in
              // selection mode; both sit on top of the same system inset.
              SliverToBoxAdapter(
                child: SizedBox(
                  height: convoProvider.isSelectionModeActive
                      ? 160 + homeBottomInset(context)
                      : homeChatBarClearance(context),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TodayShortcut extends StatelessWidget {
  const _TodayShortcut({required this.title, required this.action, required this.onTap, this.nodeCount});

  final String title;
  final String action;
  final VoidCallback onTap;
  final ValueListenable<int?>? nodeCount;

  Widget _label(BuildContext context, int? count) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final suffix = count == null ? '' : (zh ? ' · $count 节点' : ' · $count nodes');
    return Text('$title$suffix', maxLines: 1, overflow: TextOverflow.ellipsis, style: HmType.caption);
  }

  @override
  Widget build(BuildContext context) => HmCard(
        onTap: onTap,
        corners: HmCard.radiusSm,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        margin: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (nodeCount case final count?)
              ValueListenableBuilder<int?>(
                valueListenable: count,
                builder: (context, value, _) => _label(context, value),
              )
            else
              _label(context, null),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(
                    action,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HmColors.text),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.arrow_forward_rounded, size: 14, color: HmColors.textSecondary),
              ],
            ),
          ],
        ),
      );
}

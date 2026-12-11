import 'dart:async';

import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/pages/workshop/workshop_page.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

const _highlightCovers = [
  AssetImage('assets/images/hollamuse-highlight.jpg'),
  AssetImage('assets/images/hollamuse-highlight-metro.jpg'),
  AssetImage('assets/images/hollamuse-highlight-expo.jpg'),
];

class TodayHighlights extends StatefulWidget {
  const TodayHighlights({super.key, required this.health});

  final Es100HealthController health;

  @override
  State<TodayHighlights> createState() => _TodayHighlightsState();
}

class _TodayHighlightsState extends State<TodayHighlights> with WidgetsBindingObserver {
  final _details = <String, Future<({ServerConversation? item, bool ok})>>{};
  List<ServerConversation> _items = const [];
  Timer? _clock;
  DateTime? _requestedDay;
  int _request = 0;
  bool _busy = false;
  bool _failed = false;
  String? _selectedId;
  bool _showReason = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh({bool manual = false}) async {
    const offset = Duration(hours: 8);
    final now = DateTime.now().toUtc().add(offset);
    final midnight = DateTime.utc(now.year, now.month, now.day);
    final noon = midnight.add(const Duration(hours: 12));
    final next = now.isBefore(noon) ? noon : midnight.add(const Duration(days: 1));
    _clock?.cancel();
    _clock = Timer(next.difference(now), () => _refresh());
    final day = midnight.subtract(const Duration(days: 1));
    if (_requestedDay != null && _requestedDay != day) {
      _request++;
      setState(() {
        _items = const [];
        _details.clear();
        _requestedDay = null;
        _busy = _failed = false;
        _selectedId = null;
        _showReason = false;
      });
    }
    if (!manual && (now.isBefore(noon) || (_requestedDay == day && !_failed))) return;
    final request = ++_request;
    setState(() {
      _requestedDay = day;
      _busy = true;
      _failed = false;
    });
    final start = day.subtract(offset);
    final end = midnight.subtract(offset);
    final items = <ServerConversation>[];
    try {
      const limit = 50;
      for (var pageOffset = 0;; pageOffset += limit) {
        final page = await getConversationsResult(
          // This endpoint filters by creation time. Late uploads can be created
          // today, so only the occurrence timestamp gets an upper bound.
          startDate: start,
          statuses: const [ConversationStatus.completed],
          limit: limit,
          offset: pageOffset,
        );
        if (!mounted || request != _request) return;
        if (!page.ok || page.truncated) throw StateError('Unable to load yesterday’s recordings');
        items.addAll(page.items.where((item) =>
            !item.occurredAt.isBefore(start) &&
            item.occurredAt.isBefore(end) &&
            !item.isLocked &&
            !item.isHiddenFromDefaultList &&
            (item.structured.isHighlight ||
                (!item.structured.isBackground &&
                    (item.structured.overview.trim().isNotEmpty || item.structured.sections.isNotEmpty)))));
        if (page.items.length < limit) break;
      }
      items.sort((a, b) {
        final salience = (b.structured.isHighlight ? 1 : 0).compareTo(a.structured.isHighlight ? 1 : 0);
        return salience != 0 ? salience : b.occurredAt.compareTo(a.occurredAt);
      });
      setState(() {
        _items = items;
        _details.clear();
        _busy = false;
        if (!items.any((item) => item.id == _selectedId)) {
          _selectedId = null;
          _showReason = false;
        }
      });
      if (manual) {
        final chinese = Localizations.localeOf(context).languageCode == 'zh';
        OmiFeedback.info(
          context,
          items.isEmpty
              ? (chinese ? '昨天还没有可用的会话纪要。' : 'No conversation notes are available for yesterday.')
              : (chinese ? '已整理 ${items.length} 条昨日高光。' : 'Updated ${items.length} highlights from yesterday.'),
        );
      }
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = _items;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final refresh = TextButton(
      onPressed: _busy ? null : () => _refresh(manual: true),
      child: Text(chinese ? '手动生成' : 'Generate now'),
    );
    if (items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HmSectionTitle(chinese ? '昨日高光' : 'Yesterday’s highlights', trailing: refresh),
          if (_busy)
            const LinearProgressIndicator()
          else
            Text(
              _failed
                  ? (chinese ? '高光读取失败，请重试。' : 'Could not load highlights. Try again.')
                  : _requestedDay == null
                      ? (chinese ? '北京时间中午 12 点更新，也可以现在生成。' : 'Updates at noon Beijing time.')
                      : (chinese ? '昨天还没有可用的会话纪要。' : 'No conversation notes are available for yesterday.'),
              style: HmType.caption,
            ),
        ],
      );
    }
    final index = items.indexWhere((item) => item.id == _selectedId);
    final selected = index < 0 ? 0 : index;
    final item = items[selected];
    void select(int next) => setState(() {
          _selectedId = items[next].id;
          _showReason = false;
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HmSectionTitle(chinese ? '昨日高光' : 'Yesterday’s highlights', trailing: refresh),
        if (items.length > 1)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (items.length <= 3)
                  for (var page = 0; page < items.length; page++)
                    Semantics(
                      selected: page == selected,
                      child: OmiIconButton(
                        label: chinese ? '第 ${page + 1} 条高光' : 'Highlight ${page + 1}',
                        onPressed: () => select(page),
                        icon: Container(
                          height: OmiSpacing.xs,
                          width: page == selected ? OmiSpacing.lg : OmiSpacing.xs,
                          decoration: BoxDecoration(
                            borderRadius: OmiRadius.pillAll,
                            color: page == selected ? HmColors.primaryFill : HmColors.textTertiary,
                          ),
                        ),
                      ),
                    )
                else ...[
                  OmiIconButton(
                    label: MaterialLocalizations.of(context).previousPageTooltip,
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: selected > 0 ? () => select(selected - 1) : null,
                  ),
                  Text('${selected + 1} / ${items.length}', style: HmType.caption),
                  OmiIconButton(
                    label: MaterialLocalizations.of(context).nextPageTooltip,
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: selected + 1 < items.length ? () => select(selected + 1) : null,
                  ),
                ],
              ],
            ),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_failed) Text(chinese ? '高光读取失败，请重试。' : 'Could not load highlights. Try again.', style: HmType.caption),
        FutureBuilder(
          key: ValueKey(item.id),
          future: _details.putIfAbsent(item.id, () => getConversationByIdResult(item.id)),
          builder: (context, snapshot) {
            final details = snapshot.data?.item ?? item;
            final origin = details.startedAt;
            final heart = widget.health.samplesDuring(details, Es100HealthMetric.heart);
            final peak = heart.isEmpty ? null : heart.reduce((a, b) => b.value > a.value ? b : a);
            final evidence = selectRecordingHighlight(
              details,
              preferredOffset:
                  peak == null || origin == null ? null : peak.timestamp - origin.millisecondsSinceEpoch / 1000,
            );
            final source = evidence?.segment;
            final time = source == null || origin == null
                ? item.occurredAt
                : origin.add(Duration(milliseconds: (source.start * 1000).round()));
            Es100HealthSample? nearbySample(Es100HealthMetric metric) {
              if (source == null || origin == null) return null;
              final target = time.millisecondsSinceEpoch / 1000;
              return widget.health
                  .samplesDuring(details, metric)
                  .where(
                      (sample) => sample.timestamp <= target && target - sample.timestamp < Duration.secondsPerMinute)
                  .lastOrNull;
            }

            final bpm = nearbySample(Es100HealthMetric.heart);
            final stress = nearbySample(Es100HealthMetric.stress);
            final mood = nearbySample(Es100HealthMetric.mood);
            void open({bool play = false}) => routeToPage(
                  context,
                  ConversationDetailPage(
                    conversation: details,
                    initialSeekStart: play ? source?.start : null,
                    initialSeekEnd: play ? source?.end : null,
                    stopAtInitialSeekEnd: play,
                    health: widget.health,
                  ),
                );
            final overview = item.structured.overview.trim();
            final reason = evidence?.reason ?? '';
            return HmCard(
              padding: EdgeInsets.zero,
              onTap: open,
              semanticLabel: item.structured.title,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 214),
                    padding: const EdgeInsets.all(OmiSpacing.md),
                    decoration: BoxDecoration(
                      color: HmColors.card,
                      borderRadius: OmiRadius.lgAll,
                      image: DecorationImage(
                        image: _highlightCovers[selected % _highlightCovers.length],
                        fit: BoxFit.cover,
                        colorFilter: ColorFilter.mode(Colors.black.withValues(alpha: 0.52), BlendMode.darken),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                item.structured.title,
                                style: HmType.secondary.copyWith(color: HmColors.mint, fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (bpm != null || stress != null || mood != null)
                              Container(
                                constraints: const BoxConstraints(maxWidth: 220),
                                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: .56),
                                  borderRadius: OmiRadius.pillAll,
                                  border: Border.all(color: HmColors.recordingPeak.withValues(alpha: .48)),
                                ),
                                child: Text(
                                  [
                                    if (bpm != null) '${bpm.value} BPM',
                                    if (stress != null) '${l10n.es100Stress} ${stress.value}',
                                    if (mood != null) es100MoodLabel(context, mood.value),
                                  ].join(' · '),
                                  style: HmType.caption.copyWith(color: Colors.white),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: OmiSpacing.md),
                        Text(
                          source != null
                              ? '“${source.text.trim()}”'
                              : overview.isEmpty
                                  ? item.structured.title
                                  : overview,
                          style: HmType.section.copyWith(color: Colors.white, height: 1.32),
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (source != null && reason.isNotEmpty)
                          InkWell(
                            onTap: () => setState(() => _showReason = !_showReason),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _showReason
                                        ? (chinese ? '收起推荐依据' : 'Hide highlight evidence')
                                        : (chinese ? '为什么推荐这句' : 'Why this highlight'),
                                    style: HmType.caption.copyWith(color: Colors.white70),
                                  ),
                                  Icon(_showReason ? Icons.expand_less : Icons.expand_more,
                                      size: 18, color: Colors.white70),
                                ],
                              ),
                            ),
                          ),
                        if (_showReason && source != null && reason.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
                            child: Text(reason, style: HmType.secondary.copyWith(color: Colors.white)),
                          ),
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment:
                                source != null && details.hasAudio() ? WrapAlignment.spaceBetween : WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: OmiSpacing.xs,
                            children: [
                              if (source != null && details.hasAudio() && !details.isLocked)
                                TextButton.icon(
                                  onPressed: () => open(play: true),
                                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                                  icon: const Icon(Icons.play_circle_outline_rounded),
                                  label: Text(
                                    '${chinese ? '原声' : l10n.play}  ${OmiDateFormat.of(context).time(time.toLocal())}',
                                  ),
                                ),
                              if (source != null)
                                RecordingDraftButton(
                                  conversationId: item.id,
                                  segmentId: source.id,
                                  excerpt: source.text,
                                  buttonStyle: TextButton.styleFrom(
                                    foregroundColor: HmColors.primaryInk,
                                    backgroundColor: HmColors.mint,
                                    padding:
                                        const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.xs),
                                  ),
                                  buttonIcon: const Icon(Icons.auto_awesome_rounded, size: 16),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (snapshot.connectionState == ConnectionState.waiting) const LinearProgressIndicator(),
                  if (snapshot.hasError || snapshot.data?.ok == false)
                    TextButton(
                      onPressed: () => setState(() => _details.remove(item.id)),
                      child: Text(l10n.retry),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

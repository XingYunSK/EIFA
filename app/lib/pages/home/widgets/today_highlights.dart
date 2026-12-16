import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/home/widgets/today_highlights_store.dart';
import 'package:omi/pages/workshop/workshop_library.dart' show workshopLabel;
import 'package:omi/pages/workshop/workshop_page.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/utils/share_text_card.dart';

const _highlightCovers = [
  AssetImage('assets/images/hollamuse-highlight.jpg'),
  AssetImage('assets/images/hollamuse-highlight-metro.jpg'),
  AssetImage('assets/images/hollamuse-highlight-expo.jpg'),
  AssetImage('assets/images/hollamuse-health-horizon.jpg'),
  AssetImage('assets/images/hollamuse-es100-hero.jpg'),
];

class _HighlightCardViewModel {
  final int signature;
  final ImageProvider<Object> coverImage;
  final TranscriptSegment? source;
  final List<String> segmentIds;
  final String quoteText;
  final String reason;
  final String excerpt;
  final bool drawerIsExcerptOnly;
  final DateTime displayTime;
  final Es100HealthSample? bpm;
  final Es100HealthSample? stress;
  final Es100HealthSample? mood;

  const _HighlightCardViewModel({
    required this.signature,
    required this.coverImage,
    required this.source,
    required this.segmentIds,
    required this.quoteText,
    required this.reason,
    required this.excerpt,
    required this.drawerIsExcerptOnly,
    required this.displayTime,
    required this.bpm,
    required this.stress,
    required this.mood,
  });
}

String _normalizeHighlightText(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  final buf = StringBuffer();
  for (final rune in raw.runes) {
    if (rune == 0x3000) {
      buf.writeCharCode(0x20);
    } else if ((rune >= 0xFF10 && rune <= 0xFF19) ||
        (rune >= 0xFF21 && rune <= 0xFF3A) ||
        (rune >= 0xFF41 && rune <= 0xFF5A)) {
      buf.writeCharCode(rune - 0xFEE0);
    } else {
      buf.writeCharCode(rune);
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

class TodayHighlights extends StatefulWidget {
  const TodayHighlights({super.key, required this.health, this.workshop = false});

  final bool workshop;

  final Es100HealthController health;

  @override
  State<TodayHighlights> createState() => _TodayHighlightsState();
}

class _TodayHighlightsState extends State<TodayHighlights> with WidgetsBindingObserver {
  final _details = <String, Future<({ServerConversation? item, bool ok})>>{};
  final _photoCoverCache = <String, ({String key, ImageProvider<Object> image})>{};
  final _cardCache = <String, _HighlightCardViewModel>{};
  List<DailyHighlightEntry> _entries = const [];
  Set<String> _dismissedIds = {};
  Timer? _clock;
  DateTime? _requestedDay;
  DateTime? _resolvedDay;
  bool _isFallback = false;
  int _request = 0;
  int _healthRevision = 0;
  int _swipeDirection = 1;
  bool _busy = false;
  bool _failed = false;
  bool _manualGenerated = false;
  String? _selectedId;
  bool _showReason = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.health.addListener(_onHealthChanged);
    _hydrateFromStore();
    _refresh();
  }

  @override
  void didUpdateWidget(covariant TodayHighlights oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.health != widget.health) {
      oldWidget.health.removeListener(_onHealthChanged);
      widget.health.addListener(_onHealthChanged);
      _healthRevision++;
      _cardCache.clear();
    }
  }

  @override
  void dispose() {
    widget.health.removeListener(_onHealthChanged);
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onHealthChanged() {
    if (!mounted) return;
    setState(() {
      _healthRevision++;
    });
  }

  void _hydrateFromStore() {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day - 1);
    _dismissedIds = TodayHighlightsStore.loadDismissedIds(day);
    final cached = TodayHighlightsStore.loadCachedHighlights(day);
    if (cached == null) return;
    _manualGenerated = cached.manualGenerated;
    final visible = cached.items.where((entry) => !_dismissedIds.contains(entry.conversation.id)).toList();
    if (visible.isEmpty) return;
    _entries = visible;
    _requestedDay = day;
    _resolvedDay = cached.resolvedDay ?? day;
    _isFallback = cached.isFallback || (_resolvedDay != null && _resolvedDay != day);
    for (final entry in visible) {
      if (entry.conversation.transcriptSegments.isNotEmpty) {
        _details[entry.conversation.id] = Future.value((item: entry.conversation, ok: true));
      }
    }
  }

  ConversationProvider? _optionalConversationProvider() {
    try {
      return Provider.of<ConversationProvider>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refresh({bool manual = false}) async {
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day);
    final noon = DateTime(now.year, now.month, now.day, 12);
    final next = now.isBefore(noon) ? noon : DateTime(now.year, now.month, now.day + 1);
    _clock?.cancel();
    _clock = Timer(next.difference(now), () => _refresh());
    final day = DateTime(now.year, now.month, now.day - 1);
    if (_requestedDay != null && _requestedDay != day) {
      _request++;
      setState(() {
        _entries = const [];
        _details.clear();
        _photoCoverCache.clear();
        _cardCache.clear();
        _dismissedIds = TodayHighlightsStore.loadDismissedIds(day);
        _requestedDay = null;
        _resolvedDay = null;
        _isFallback = false;
        _manualGenerated = false;
        _busy = _failed = false;
        _selectedId = null;
        _showReason = false;
      });
    } else {
      _dismissedIds = TodayHighlightsStore.loadDismissedIds(day);
    }
    final waitingUntilNoon = !widget.workshop && now.isBefore(noon) && !_manualGenerated;
    if (!manual && (waitingUntilNoon || (_requestedDay == day && !_failed))) return;
    if (manual) {
      if (!widget.workshop) _manualGenerated = true;
      _details.clear();
      _cardCache.clear();
    }
    final prevIds = [for (final entry in _entries) highlightEntryKey(entry)];
    final prevSelectedId = _selectedId;
    final request = ++_request;
    setState(() {
      _requestedDay = day;
      _busy = true;
      _failed = false;
    });
    final start = day;
    final end = midnight;
    try {
      List<DailyHighlightEntry> rawCandidates;
      DateTime resolvedDay = day;
      bool isFallback = false;
      final endpointResult = await getDailyHighlightsResult(
        startDate: start,
        endDate: end,
        limit: kMaxYesterdayHighlights + _dismissedIds.length,
        fallbackDays: kHighlightFallbackDays,
      );
      if (!mounted || request != _request) return;

      if (endpointResult.supported) {
        if (!endpointResult.ok) throw StateError('Unable to load yesterday’s highlights');
        rawCandidates = endpointResult.items;
        resolvedDay = TodayHighlightsStore.parseDayKey(endpointResult.resolvedDate) ?? day;
        isFallback = endpointResult.isFallback || resolvedDay != day;
      } else {
        final fromProvider = manual
            ? null
            : tryCollectWithFallbackFromProvider(
                _optionalConversationProvider(),
                start,
                end,
                dismissedIds: _dismissedIds,
              );
        if (fromProvider != null) {
          rawCandidates = [for (final conv in fromProvider.items) DailyHighlightEntry(conversation: conv)];
          resolvedDay = fromProvider.resolvedDay;
          isFallback = fromProvider.isFallback;
        } else {
          final collected = <ServerConversation>[];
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
            if (!page.ok) throw StateError('Unable to load yesterday’s recordings');
            collected.addAll(page.items.where(
              (item) => !_dismissedIds.contains(item.id) && isHighlightConversationEligible(item, start, end),
            ));
            if (page.truncated) {
              if (collected.isEmpty) throw StateError('Unable to load yesterday’s recordings');
              break;
            }
            if (page.items.length < limit) break;
          }
          if (collected.isNotEmpty) {
            rawCandidates = [for (final conv in collected) DailyHighlightEntry(conversation: conv)];
          } else {
            final fallbackStart = DateTime(start.year, start.month, start.day - kHighlightFallbackDays);
            final lookbackPool = <ServerConversation>[];
            for (var pageOffset = 0;; pageOffset += limit) {
              final page = await getConversationsResult(
                startDate: fallbackStart,
                endDate: start,
                statuses: const [ConversationStatus.completed],
                limit: limit,
                offset: pageOffset,
              );
              if (!mounted || request != _request) return;
              if (!page.ok) break;
              lookbackPool.addAll(page.items);
              if (page.truncated || page.items.length < limit) break;
            }
            final fallback = resolveRecentFallbackConversations(
              lookbackPool,
              fallbackStart: fallbackStart,
              yesterdayStart: start,
              dismissedIds: _dismissedIds,
            );
            rawCandidates = [for (final conv in fallback.items) DailyHighlightEntry(conversation: conv)];
            if (fallback.resolvedDay != null && fallback.items.isNotEmpty) {
              resolvedDay = fallback.resolvedDay!;
              isFallback = true;
            }
          }
        }
      }

      final ranked = rankHighlightCandidates(
        rawCandidates,
        dismissedIds: _dismissedIds,
        health: widget.health,
        limit: kMaxYesterdayHighlights,
      );
      if (!mounted || request != _request) return;

      final keepIds = ranked.items.map((e) => e.conversation.id).toSet();
      final keepEntryKeys = ranked.items.map(highlightEntryKey).toSet();
      _details.removeWhere((id, _) => !keepIds.contains(id));
      _photoCoverCache.removeWhere((id, _) => !keepIds.contains(id));
      _cardCache.removeWhere((key, _) => !keepEntryKeys.contains(key));
      for (final entry in ranked.items) {
        final conv = entry.conversation;
        if (conv.transcriptSegments.isNotEmpty) {
          _details[conv.id] = Future.value((item: conv, ok: true));
        }
      }

      await TodayHighlightsStore.saveCachedHighlights(
        day,
        items: ranked.items,
        totalCandidates: ranked.totalCandidates,
        manualGenerated: _manualGenerated ||
            (widget.workshop && (TodayHighlightsStore.loadCachedHighlights(day)?.manualGenerated ?? false)),
        resolvedDay: ranked.items.isEmpty ? null : resolvedDay,
        isFallback: ranked.items.isNotEmpty && isFallback,
      );
      if (!mounted || request != _request) return;

      setState(() {
        _entries = ranked.items;
        _resolvedDay = ranked.items.isEmpty ? null : resolvedDay;
        _isFallback = ranked.items.isNotEmpty && isFallback;
        _busy = false;
        if (manual &&
            ranked.items.length > 1 &&
            prevSelectedId != null &&
            prevIds.length == ranked.items.length &&
            [for (var i = 0; i < prevIds.length; i++) if (prevIds[i] != highlightEntryKey(ranked.items[i])) i]
                .isEmpty) {
          final currentIndex = ranked.items.indexWhere((entry) => highlightEntryKey(entry) == prevSelectedId);
          final nextIndex = currentIndex < 0 ? 0 : (currentIndex + 1) % ranked.items.length;
          _selectedId = highlightEntryKey(ranked.items[nextIndex]);
          _showReason = false;
        } else if (!ranked.items.any((entry) => highlightEntryKey(entry) == _selectedId)) {
          _selectedId = null;
          _showReason = false;
        }
      });
      _prefetchAdjacent(0);
      if (manual && mounted) {
        final l10n = context.l10n;
        final String feedbackMessage;
        if (ranked.items.isEmpty) {
          feedbackMessage = l10n.highlightsEmptyYesterday;
        } else if (isFallback) {
          feedbackMessage = l10n.recentHighlightsUpdatedCount(
            ranked.items.length,
            OmiDateFormat.of(context).monthDay(resolvedDay),
          );
        } else {
          feedbackMessage = l10n.highlightsUpdatedCount(ranked.items.length);
        }
        OmiFeedback.info(context, feedbackMessage);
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

  void _prefetchAdjacent(int currentIndex) {
    if (_entries.length <= 1) return;
    final nextIndex = (currentIndex + 1) % _entries.length;
    final nextConv = _entries[nextIndex].conversation;
    if (nextConv.transcriptSegments.isEmpty) {
      _details.putIfAbsent(nextConv.id, () => getConversationByIdResult(nextConv.id));
    }
  }

  ImageProvider<Object> _resolveCoverImage(ServerConversation details, DateTime localTime) {
    for (final photo in details.photos) {
      if (photo.discarded || photo.base64.isEmpty) continue;
      final cacheKey = '${photo.id}:${photo.base64.length}:${photo.base64.hashCode}';
      final cached = _photoCoverCache[details.id];
      if (cached != null && cached.key == cacheKey) return cached.image;
      try {
        final raw = photo.base64;
        final comma = raw.indexOf(',');
        final payload = comma >= 0 && raw.substring(0, comma).contains('base64') ? raw.substring(comma + 1) : raw;
        final bytes = base64Decode(payload);
        if (bytes.isNotEmpty) {
          final image = MemoryImage(bytes);
          _photoCoverCache[details.id] = (key: cacheKey, image: image);
          return image;
        }
      } catch (_) {}
    }
    var hash = 0x811c9dc5;
    void mix(String value) {
      for (final unit in value.codeUnits) {
        hash ^= unit;
        hash = (hash * 0x01000193) & 0x7fffffff;
      }
    }

    mix(details.id);
    mix(details.structured.category);
    mix('${localTime.hour ~/ 6}');
    return _highlightCovers[hash % _highlightCovers.length];
  }

  Es100HealthSample? _sampleInWindow(
    ServerConversation details,
    Es100HealthMetric metric, {
    required double windowStartSec,
    required double windowEndSec,
    required bool pickMax,
  }) {
    final samples = widget.health
        .samplesDuring(details, metric)
        .where((sample) => sample.timestamp >= windowStartSec && sample.timestamp <= windowEndSec);
    if (samples.isEmpty) return null;
    if (pickMax) {
      return samples.reduce((a, b) => b.value >= a.value ? b : a);
    }
    final midSec = (windowStartSec + windowEndSec) / 2.0;
    return samples.reduce((a, b) => (a.timestamp - midSec).abs() <= (b.timestamp - midSec).abs() ? a : b);
  }

  _HighlightCardViewModel _viewModelFor(DailyHighlightEntry entry, ServerConversation details) {
    final signature = Object.hash(
      details.id,
      details.transcriptSegments.length,
      details.photos.length,
      details.structured.title,
      details.structured.overview,
      details.structured.highlightQuote,
      details.structured.highlightReason,
      entry.quote,
      entry.reason,
      _healthRevision,
    );
    final entryKey = highlightEntryKey(entry);
    final cached = _cardCache[entryKey];
    if (cached != null && cached.signature == signature) {
      return cached;
    }

    final origin = details.startedAt;
    final heart = widget.health.samplesDuring(details, Es100HealthMetric.heart);
    final peak = heart.isEmpty ? null : heart.reduce((a, b) => b.value > a.value ? b : a);
    final preferredOffset =
        (peak == null || origin == null) ? null : peak.timestamp - origin.millisecondsSinceEpoch / 1000;
    final entrySegment = entry.segmentId == null
        ? null
        : details.transcriptSegments.where((s) => s.id == entry.segmentId).firstOrNull;
    final evidence = entrySegment != null ? null : selectRecordingHighlight(details, preferredOffset: preferredOffset);
    final source = entrySegment ?? evidence?.segment;
    final segmentIds = evidence?.segmentIds ?? (source != null && source.id.isNotEmpty ? [source.id] : const <String>[]);

    final spanStart = source?.start ?? entry.segmentStart;
    final spanEnd = source?.end ?? entry.segmentEnd;
    final displayTime = (spanStart == null || origin == null)
        ? entry.conversation.occurredAt
        : origin.add(Duration(milliseconds: (spanStart * 1000).round()));

    Es100HealthSample? bpm;
    Es100HealthSample? stress;
    Es100HealthSample? mood;
    if (origin != null && spanStart != null) {
      final originSec = origin.millisecondsSinceEpoch / 1000;
      final windowStartSec = originSec + spanStart - 30.0;
      final windowEndSec = originSec + (spanEnd ?? spanStart) + 30.0;
      bpm = _sampleInWindow(
        details,
        Es100HealthMetric.heart,
        windowStartSec: windowStartSec,
        windowEndSec: windowEndSec,
        pickMax: true,
      );
      stress = _sampleInWindow(
        details,
        Es100HealthMetric.stress,
        windowStartSec: windowStartSec,
        windowEndSec: windowEndSec,
        pickMax: false,
      );
      mood = _sampleInWindow(
        details,
        Es100HealthMetric.mood,
        windowStartSec: windowStartSec,
        windowEndSec: windowEndSec,
        pickMax: false,
      );
    }

    final explicitQuote = _normalizeHighlightText(details.structured.highlightQuote);
    final explicitReason = _normalizeHighlightText(details.structured.highlightReason);
    final serverQuote = _normalizeHighlightText(entry.quote);
    final serverReason = _normalizeHighlightText(entry.reason);
    final evidenceQuote = _normalizeHighlightText(evidence?.quote);
    final rawExcerpt = _normalizeHighlightText(source?.text);
    final claimInsight =
        (evidence != null && evidence.fromClaim) ? _normalizeHighlightText(evidence.reason) : '';
    final sectionHeading =
        (evidence != null && !evidence.fromClaim) ? _normalizeHighlightText(evidence.reason) : '';
    final overview = _normalizeHighlightText(details.structured.overview);
    final title = _normalizeHighlightText(details.structured.title);

    final hasExplicitAiQuote = explicitQuote.isNotEmpty || evidenceQuote.isNotEmpty;
    final hasDistinctServerAiQuote = serverQuote.isNotEmpty && serverQuote != rawExcerpt;

    final String quoteText;
    final String reason;
    final String excerpt;
    final bool drawerIsExcerptOnly;

    if (hasExplicitAiQuote) {
      quoteText = explicitQuote.isNotEmpty ? explicitQuote : evidenceQuote;
      reason = explicitReason.isNotEmpty
          ? explicitReason
          : (serverReason.isNotEmpty && serverReason != rawExcerpt ? serverReason : '');
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = reason.isEmpty && excerpt.isNotEmpty;
    } else if (hasDistinctServerAiQuote) {
      quoteText = serverQuote;
      reason = (serverReason.isNotEmpty && serverReason != rawExcerpt) ? serverReason : '';
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = reason.isEmpty && excerpt.isNotEmpty;
    } else if (claimInsight.isNotEmpty) {
      quoteText = claimInsight;
      reason = '';
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = excerpt.isNotEmpty;
    } else if (overview.isNotEmpty) {
      quoteText = overview;
      reason = '';
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = excerpt.isNotEmpty;
    } else if (sectionHeading.isNotEmpty) {
      quoteText = sectionHeading;
      reason = '';
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = excerpt.isNotEmpty;
    } else if (title.isNotEmpty) {
      quoteText = title;
      reason = '';
      excerpt = (rawExcerpt.isNotEmpty && rawExcerpt != quoteText) ? '“$rawExcerpt”' : '';
      drawerIsExcerptOnly = excerpt.isNotEmpty;
    } else {
      quoteText = rawExcerpt.isNotEmpty ? '“$rawExcerpt”' : '';
      reason = serverReason;
      excerpt = '';
      drawerIsExcerptOnly = false;
    }

    final vm = _HighlightCardViewModel(
      signature: signature,
      coverImage: _resolveCoverImage(details, displayTime.toLocal()),
      source: source,
      segmentIds: segmentIds,
      quoteText: quoteText,
      reason: reason,
      excerpt: excerpt,
      drawerIsExcerptOnly: drawerIsExcerptOnly,
      displayTime: displayTime,
      bpm: bpm,
      stress: stress,
      mood: mood,
    );
    _cardCache[entryKey] = vm;
    return vm;
  }

  void _selectIndex(int next, int direction) {
    if (next < 0 || next >= _entries.length) return;
    setState(() {
      _swipeDirection = direction;
      _selectedId = highlightEntryKey(_entries[next]);
      _showReason = false;
    });
    _prefetchAdjacent(next);
  }

  Future<void> _shareHighlight(
    BuildContext context,
    ServerConversation details,
    _HighlightCardViewModel vm,
  ) async {
    final l10n = context.l10n;
    final parts = <String>[
      vm.quoteText,
      OmiDateFormat.of(context).dateTime(vm.displayTime.toLocal()),
    ];
    final bio = [
      if (vm.bpm != null) '${vm.bpm!.value} BPM',
      if (vm.stress != null) '${l10n.es100Stress} ${vm.stress!.value}',
      if (vm.mood != null) es100MoodLabel(context, vm.mood!.value),
    ].join(' · ');
    if (bio.isNotEmpty) parts.add(bio);
    if (vm.reason.isNotEmpty) parts.add(vm.reason);

    await shareTextCard(
      context,
      title: details.structured.title,
      text: parts.join('\n\n'),
      filename: 'highlight-${details.id}',
    );
  }

  Future<void> _dismissHighlight(DailyHighlightEntry entry, int removedIndex) async {
    final now = DateTime.now();
    final day = _requestedDay ?? DateTime(now.year, now.month, now.day - 1);
    final id = entry.conversation.id;
    final updatedDismissed = await TodayHighlightsStore.dismissHighlight(day, id);
    if (!mounted) return;
    final nextEntries = _entries.where((e) => e.conversation.id != id).toList();
    setState(() {
      _dismissedIds = updatedDismissed;
      _entries = nextEntries;
      _showReason = false;
      if (nextEntries.isEmpty) {
        _selectedId = null;
      } else {
        final safeIndex = removedIndex.clamp(0, nextEntries.length - 1);
        _selectedId = highlightEntryKey(nextEntries[safeIndex]);
      }
    });
    await TodayHighlightsStore.saveCachedHighlights(
      day,
      items: nextEntries,
      totalCandidates: nextEntries.length,
      manualGenerated: _manualGenerated,
      resolvedDay: _resolvedDay,
      isFallback: _isFallback,
    );
    if (!mounted) return;
    final l10n = context.l10n;
    await OmiFeedback.undo(
      context,
      l10n.highlightHidden,
      icon: Icons.visibility_off_outlined,
      onUndo: () async {
        final restoredIds = await TodayHighlightsStore.restoreHighlight(day, id);
        if (!mounted) return;
        final restoredList = [..._entries];
        final insertAt = removedIndex.clamp(0, restoredList.length);
        restoredList.insert(insertAt, entry);
        setState(() {
          _dismissedIds = restoredIds;
          _entries = restoredList;
          _selectedId = restoredList.isEmpty
              ? null
              : highlightEntryKey(
                  restoredList.firstWhere((e) => e.conversation.id == id, orElse: () => restoredList.first),
                );
        });
        await TodayHighlightsStore.saveCachedHighlights(
          day,
          items: restoredList,
          totalCandidates: restoredList.length,
          manualGenerated: _manualGenerated,
          resolvedDay: _resolvedDay,
          isFallback: _isFallback,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final entries = _entries;
    final onRefresh = _busy ? null : () => _refresh(manual: true);
    final refresh = widget.workshop
        ? OmiIconButton(
            label: l10n.refresh,
            icon: OmiActivityRing(
              active: _busy,
              color: HmColors.textSecondary,
              diameter: 20,
              child: const Icon(Icons.refresh_rounded, size: 20),
            ),
            color: HmColors.textSecondary,
            onPressed: onRefresh,
          )
        : TextButton(onPressed: onRefresh, child: Text(l10n.generateNow));
    if (entries.isEmpty) {
      final emptyTitle =
          widget.workshop ? workshopLabel(context, '近期高光', 'Recent highlights') : l10n.yesterdaysHighlights;
      final emptyMessage = widget.workshop
          ? workshopLabel(
              context,
              '最近暂无可用高光，录音整理后可在这里选片段写图文。',
              'No recent highlights. Once a recording is processed, choose an excerpt here to start a draft.',
            )
          : _requestedDay == null
              ? l10n.highlightsUpdateAtNoon
              : l10n.highlightsEmptyYesterday;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HmSectionTitle(emptyTitle, trailing: refresh),
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
              child: Center(child: OmiSpinner(size: OmiSpinnerSize.small)),
            )
          else
            Text(
              _failed ? l10n.highlightsLoadFailed : emptyMessage,
              style: HmType.caption,
            ),
        ],
      );
    }
    final index = entries.indexWhere((entry) => highlightEntryKey(entry) == _selectedId);
    final selected = index < 0 ? 0 : index;
    final entry = entries[selected];
    final item = entry.conversation;

    final inlineDots = entries.length > 1 && entries.length <= 3
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var page = 0; page < entries.length; page++)
                Semantics(
                  selected: page == selected,
                  child: OmiIconButton(
                    label: l10n.highlightIndexLabel(page + 1),
                    onPressed: () => _selectIndex(page, page >= selected ? 1 : -1),
                    icon: Container(
                      height: OmiSpacing.xs,
                      width: page == selected ? OmiSpacing.lg : OmiSpacing.xs,
                      decoration: BoxDecoration(
                        borderRadius: OmiRadius.pillAll,
                        color: page == selected ? HmColors.primaryFill : HmColors.textTertiary,
                      ),
                    ),
                  ),
                ),
            ],
          )
        : null;
    final inlinePager = entries.length > 3
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OmiIconButton(
                label: MaterialLocalizations.of(context).previousPageTooltip,
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                color: HmColors.textSecondary,
                onPressed: selected > 0 ? () => _selectIndex(selected - 1, -1) : null,
              ),
              Text(
                '${selected + 1} / ${entries.length}',
                style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits),
              ),
              OmiIconButton(
                label: MaterialLocalizations.of(context).nextPageTooltip,
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                color: HmColors.textSecondary,
                onPressed: selected + 1 < entries.length ? () => _selectIndex(selected + 1, 1) : null,
              ),
            ],
          )
        : null;
    final headerTrailing = (inlineDots == null && inlinePager == null)
        ? refresh
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (inlineDots != null) inlineDots,
              if (inlinePager != null) inlinePager,
              refresh,
            ],
          );

    final sectionTitle = (widget.workshop || _isFallback) && _resolvedDay != null
        ? l10n.recentHighlightsWithDate(OmiDateFormat.of(context).monthDay(_resolvedDay!))
        : l10n.yesterdaysHighlights;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HmSectionTitle(sectionTitle, trailing: headerTrailing),
        if (_busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
            child: Center(child: OmiSpinner(size: OmiSpinnerSize.small)),
          ),
        if (_failed)
          Text(
            l10n.highlightsLoadFailed,
            style: HmType.caption,
          ),
        GestureDetector(
          key: const Key('today_highlights_swipe_area'),
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: entries.length <= 1
              ? null
              : (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity < -250 && selected + 1 < entries.length) {
                    _selectIndex(selected + 1, 1);
                  } else if (velocity > 250 && selected > 0) {
                    _selectIndex(selected - 1, -1);
                  }
                },
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              final offset = Tween<Offset>(
                begin: Offset(0.06 * _swipeDirection, 0),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: offset, child: child),
              );
            },
            child: FutureBuilder(
              key: ValueKey(highlightEntryKey(entry)),
              future: _details.putIfAbsent(item.id, () => getConversationByIdResult(item.id)),
              builder: (context, snapshot) {
                final details = snapshot.data?.item ?? item;
                final vm = _viewModelFor(entry, details);
                final source = vm.source;
                final hasDrawerContent = vm.reason.isNotEmpty || vm.excerpt.isNotEmpty;
                final isZh = Localizations.localeOf(context).languageCode == 'zh';
                final drawerToggleLabel = vm.drawerIsExcerptOnly
                    ? (_showReason
                        ? (isZh ? '收起原声片段' : 'Hide original excerpt')
                        : (isZh ? '查看原声片段' : 'View original excerpt'))
                    : (_showReason ? l10n.hideHighlightEvidence : l10n.whyThisHighlight);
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

                return HmCard(
                  corners: HmCard.radiusLg,
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _HighlightCover(
                        image: vm.coverImage,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              button: true,
                              label: details.structured.title,
                              child: InkWell(
                                onTap: open,
                                borderRadius: OmiRadius.mdAll,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            details.structured.title,
                                            style: HmType.posterMetadata.copyWith(color: HmColors.mint),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (vm.bpm != null || vm.stress != null || vm.mood != null)
                                          Container(
                                            constraints: const BoxConstraints(maxWidth: 220),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: .56),
                                              borderRadius: OmiRadius.pillAll,
                                              border: Border.all(color: HmColors.recordingPeak.withValues(alpha: .48)),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (vm.bpm != null) ...[
                                                  const Icon(Icons.favorite_rounded,
                                                      size: 12, color: HmColors.recordingHeartTrace),
                                                  const SizedBox(width: OmiSpacing.xxs),
                                                ],
                                                Flexible(
                                                  child: Text(
                                                    [
                                                      if (vm.bpm != null) '${vm.bpm!.value} BPM',
                                                      if (vm.stress != null) '${l10n.es100Stress} ${vm.stress!.value}',
                                                      if (vm.mood != null) es100MoodLabel(context, vm.mood!.value),
                                                    ].join(' · '),
                                                    style: HmType.caption.copyWith(
                                                        color: Colors.white, fontFeatures: HmType.recordingDigits),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: OmiSpacing.md),
                                    Text(
                                      vm.quoteText,
                                      style: HmType.posterTitle.copyWith(height: 1.35),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (hasDrawerContent)
                              Semantics(
                                button: true,
                                expanded: _showReason,
                                child: InkWell(
                                  onTap: () => setState(() => _showReason = !_showReason),
                                  borderRadius: OmiRadius.smAll,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: kOmiMinTapTarget,
                                      minHeight: kOmiMinTapTarget,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            drawerToggleLabel,
                                            style: HmType.caption.copyWith(color: Colors.white70),
                                          ),
                                          Icon(
                                            _showReason ? Icons.expand_less : Icons.expand_more,
                                            size: 18,
                                            color: Colors.white70,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (_showReason && hasDrawerContent)
                              Padding(
                                padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
                                child: Text(
                                  vm.reason.isNotEmpty ? vm.reason : vm.excerpt,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: (vm.reason.isNotEmpty ? HmType.secondary : HmType.caption).copyWith(
                                    color: vm.reason.isNotEmpty ? Colors.white : Colors.white.withValues(alpha: 0.85),
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: OmiSpacing.xs,
                                runSpacing: OmiSpacing.xs,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (source != null && details.hasAudio() && !details.isLocked)
                                        TextButton(
                                          onPressed: () => open(play: true),
                                          style: TextButton.styleFrom(
                                            foregroundColor: Colors.white,
                                            minimumSize: const Size(kOmiMinTapTarget, kOmiMinTapTarget),
                                            padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs),
                                          ),
                                          child: Text(
                                            '${l10n.playOriginalAudio}  ${OmiDateFormat.of(context).time(vm.displayTime.toLocal())} ↗',
                                            style: HmType.caption
                                                .copyWith(color: Colors.white, fontFeatures: HmType.recordingDigits),
                                          ),
                                        ),
                                      OmiIconButton(
                                        key: const Key('highlight_share_button'),
                                        label: l10n.shareHighlight,
                                        icon: const Icon(Icons.ios_share_rounded, size: 18),
                                        color: Colors.white,
                                        onPressed: () => _shareHighlight(context, details, vm),
                                      ),
                                      if (!widget.workshop)
                                        OmiIconButton(
                                          key: const Key('highlight_dismiss_button'),
                                          label: l10n.hideHighlight,
                                          icon: const Icon(Icons.visibility_off_outlined, size: 18),
                                          color: Colors.white70,
                                          onPressed: () => _dismissHighlight(entry, selected),
                                        ),
                                    ],
                                  ),
                                  if (source != null &&
                                      vm.segmentIds.isNotEmpty &&
                                      vm.segmentIds.every((id) => id.isNotEmpty) &&
                                      !details.isLocked)
                                    RecordingDraftButton(
                                      conversationId: item.id,
                                      segmentIds: vm.segmentIds,
                                      excerpt: source.text,
                                      buttonStyle: TextButton.styleFrom(
                                        foregroundColor: const Color(0xFF0B0C0F),
                                        backgroundColor: Colors.white,
                                        shape: const StadiumBorder(),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: OmiSpacing.md, vertical: OmiSpacing.xs),
                                      ),
                                      buttonIcon: const Icon(Icons.auto_awesome_rounded, size: 16),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (snapshot.connectionState == ConnectionState.waiting)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                          child: Center(child: OmiSpinner(size: OmiSpinnerSize.small)),
                        ),
                      if (snapshot.hasError || snapshot.data?.ok == false)
                        TextButton(
                          onPressed: () => setState(() => _details.remove(item.id)),
                          child: Text(l10n.tryAgain),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _HighlightCover extends StatelessWidget {
  const _HighlightCover({required this.image, required this.child});

  final ImageProvider<Object> image;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 210),
        decoration: BoxDecoration(
          color: HmColors.posterBackground,
          image: DecorationImage(image: image, fit: BoxFit.cover),
        ),
        child: Container(
          padding: const EdgeInsets.all(OmiSpacing.md),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black54, Colors.black45, Colors.black87],
            ),
          ),
          child: child,
        ),
      );
}

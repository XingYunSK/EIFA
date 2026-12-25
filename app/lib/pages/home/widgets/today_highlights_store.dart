import 'dart:convert';
import 'dart:math';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/services/es100/health.dart';

const int kMaxYesterdayHighlights = 5;
const int kHighlightFallbackDays = 14;

class CachedDailyHighlights {
  final List<DailyHighlightEntry> items;
  final int totalCandidates;
  final bool manualGenerated;
  final DateTime? resolvedDay;
  final bool isFallback;

  const CachedDailyHighlights({
    required this.items,
    required this.totalCandidates,
    required this.manualGenerated,
    this.resolvedDay,
    this.isFallback = false,
  });
}

class TodayHighlightsStore {
  static String dayKey(DateTime day) {
    final y = day.year.toString().padLeft(4, '0');
    final m = day.month.toString().padLeft(2, '0');
    final d = day.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime? parseDayKey(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  static String _ownerScope() {
    final uid = SharedPreferencesUtil().uid.trim();
    return uid.isEmpty ? 'anon' : uid;
  }

  static String _lastDayKey(String scope) => 'today_highlights_last_day.$scope';
  static String _cacheKey(String scope, String day) => 'today_highlights_cache.$scope.$day';
  static String _dismissedKey(String scope, String day) => 'today_highlights_dismissed.$scope.$day';

  static void _prunePreviousDayIfNeeded(String scope, String currentDay) {
    final prefs = SharedPreferencesUtil();
    final lastKey = _lastDayKey(scope);
    final previousDay = prefs.getString(lastKey);
    if (previousDay.isNotEmpty && previousDay != currentDay) {
      prefs.remove(_cacheKey(scope, previousDay));
      prefs.remove(_dismissedKey(scope, previousDay));
    }
    if (previousDay != currentDay) {
      prefs.saveString(lastKey, currentDay);
    }
  }

  static CachedDailyHighlights? loadCachedHighlights(DateTime day) {
    final scope = _ownerScope();
    final currentDay = dayKey(day);
    final raw = SharedPreferencesUtil().getString(_cacheKey(scope, currentDay));
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final rawItems = decoded['items'];
      if (rawItems is! List) return null;
      final items = <DailyHighlightEntry>[];
      for (final row in rawItems) {
        if (row is! Map) continue;
        try {
          items.add(DailyHighlightEntry.fromJson(
            row is Map<String, dynamic> ? row : Map<String, dynamic>.from(row),
          ));
        } catch (_) {
          continue;
        }
      }
      if (items.isEmpty) return null;
      final total = (decoded['total_candidates'] as num?)?.toInt() ?? items.length;
      final manual = decoded['manual_generated'] == true;
      final resolvedDay = parseDayKey(decoded['resolved_date'] as String?);
      final isFallback = decoded['is_fallback'] == true;
      return CachedDailyHighlights(
        items: items,
        totalCandidates: total,
        manualGenerated: manual,
        resolvedDay: resolvedDay,
        isFallback: isFallback,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveCachedHighlights(
    DateTime day, {
    required List<DailyHighlightEntry> items,
    required int totalCandidates,
    required bool manualGenerated,
    DateTime? resolvedDay,
    bool isFallback = false,
  }) async {
    final scope = _ownerScope();
    final currentDay = dayKey(day);
    _prunePreviousDayIfNeeded(scope, currentDay);
    final payload = jsonEncode({
      'total_candidates': totalCandidates,
      'manual_generated': manualGenerated,
      if (resolvedDay != null) 'resolved_date': dayKey(resolvedDay),
      'is_fallback': isFallback,
      'items': items.map((entry) => entry.toJson()).toList(),
    });
    await SharedPreferencesUtil().saveString(_cacheKey(scope, currentDay), payload);
  }

  static Set<String> loadDismissedIds(DateTime day) {
    final scope = _ownerScope();
    final currentDay = dayKey(day);
    final raw = SharedPreferencesUtil().getString(_dismissedKey(scope, currentDay));
    if (raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded.whereType<String>().where((id) => id.isNotEmpty).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<Set<String>> dismissHighlight(DateTime day, String conversationId) async {
    final scope = _ownerScope();
    final currentDay = dayKey(day);
    _prunePreviousDayIfNeeded(scope, currentDay);
    final updated = loadDismissedIds(day)..add(conversationId);
    await SharedPreferencesUtil().saveString(_dismissedKey(scope, currentDay), jsonEncode(updated.toList()));
    return updated;
  }

  static Future<Set<String>> restoreHighlight(DateTime day, String conversationId) async {
    final scope = _ownerScope();
    final currentDay = dayKey(day);
    final updated = loadDismissedIds(day)..remove(conversationId);
    await SharedPreferencesUtil().saveString(_dismissedKey(scope, currentDay), jsonEncode(updated.toList()));
    return updated;
  }
}

bool isHighlightConversationEligible(ServerConversation item, DateTime start, DateTime end) {
  if (item.status != ConversationStatus.completed) return false;
  if (item.occurredAt.isBefore(start) || !item.occurredAt.isBefore(end)) return false;
  if (item.isLocked || item.isHiddenFromDefaultList) return false;
  if (item.structured.isHighlight) return true;
  if (item.structured.isBackground) return false;
  return item.structured.overview.trim().isNotEmpty || item.structured.sections.isNotEmpty;
}

List<ServerConversation>? tryCollectFromProvider(
  ConversationProvider? provider,
  DateTime start,
  DateTime end,
) {
  if (provider == null) return null;
  if (provider.isLoadingConversations) return null;
  if (provider.previousQuery.isNotEmpty ||
      provider.selectedFolderId != null ||
      provider.selectedSpeakerId != null ||
      provider.selectedStartDate != null ||
      provider.selectedEndDate != null ||
      provider.showStarredOnly) {
    return null;
  }
  final loaded = provider.conversations;
  if (loaded.isEmpty) return null;
  final coversWindow = !loaded.last.createdAt.isAfter(start);
  if (!coversWindow) return null;

  final matches = [
    for (final item in loaded)
      if (isHighlightConversationEligible(item, start, end)) item,
  ];
  return matches.isEmpty ? null : matches;
}

({List<ServerConversation> items, DateTime? resolvedDay}) resolveRecentFallbackConversations(
  Iterable<ServerConversation> pool, {
  required DateTime fallbackStart,
  required DateTime yesterdayStart,
  required Set<String> dismissedIds,
}) {
  final buckets = <DateTime, List<ServerConversation>>{};
  for (final item in pool) {
    if (dismissedIds.contains(item.id)) continue;
    if (!isHighlightConversationEligible(item, fallbackStart, yesterdayStart)) continue;
    final local = item.occurredAt.toLocal();
    final dayBucket = DateTime(local.year, local.month, local.day);
    (buckets[dayBucket] ??= <ServerConversation>[]).add(item);
  }
  if (buckets.isEmpty) return (items: const <ServerConversation>[], resolvedDay: null);
  final latestDay = buckets.keys.reduce((a, b) => a.isAfter(b) ? a : b);
  return (items: buckets[latestDay]!, resolvedDay: latestDay);
}

({List<ServerConversation> items, DateTime resolvedDay, bool isFallback})? tryCollectWithFallbackFromProvider(
  ConversationProvider? provider,
  DateTime yesterdayStart,
  DateTime todayStart, {
  required Set<String> dismissedIds,
  int fallbackDays = kHighlightFallbackDays,
}) {
  final primary = tryCollectFromProvider(provider, yesterdayStart, todayStart);
  if (primary != null) {
    final visible = primary.where((c) => !dismissedIds.contains(c.id)).toList();
    if (visible.isNotEmpty) {
      return (items: visible, resolvedDay: yesterdayStart, isFallback: false);
    }
  }
  if (provider == null || provider.isLoadingConversations || provider.conversations.isEmpty) return null;
  if (provider.previousQuery.isNotEmpty ||
      provider.selectedFolderId != null ||
      provider.selectedSpeakerId != null ||
      provider.selectedStartDate != null ||
      provider.selectedEndDate != null ||
      provider.showStarredOnly) {
    return null;
  }
  final fallbackStart = DateTime(yesterdayStart.year, yesterdayStart.month, yesterdayStart.day - fallbackDays);
  if (provider.conversations.last.createdAt.isAfter(fallbackStart)) return null;
  final fallback = resolveRecentFallbackConversations(
    provider.conversations,
    fallbackStart: fallbackStart,
    yesterdayStart: yesterdayStart,
    dismissedIds: dismissedIds,
  );
  if (fallback.items.isEmpty || fallback.resolvedDay == null) return null;
  return (items: fallback.items, resolvedDay: fallback.resolvedDay!, isFallback: true);
}

double _clientBaseScore(ServerConversation item) {
  var score = 0.0;
  final s = item.structured;
  if (s.isHighlight) score += 3.0;
  if (item.starred) score += 2.5;
  if ((s.highlightQuote?.trim().isNotEmpty ?? false) || s.highlightSegmentIds.isNotEmpty) {
    score += 1.5;
  }
  if (item.photos.any((p) => !p.discarded && p.base64.isNotEmpty)) {
    score += 1.0;
  }
  final evidence = selectRecordingHighlight(item);
  if (evidence != null && !isFillerHighlightText(evidence.segment.text)) {
    score += 0.8;
  }
  score += min(s.noteClaims.length, 5) * 0.2;
  score += min(s.sections.length, 4) * 0.25;
  score += min(s.actionItems.length, 3) * 0.2;
  final durationMinutes = item.getDurationInSeconds() / 60.0;
  if (durationMinutes > 0) {
    score += min(durationMinutes, 30.0) * 0.05;
  }
  return score;
}

double _biometricBoost(ServerConversation item, Es100HealthController health) {
  var boost = 0.0;
  final heart = health.samplesDuring(item, Es100HealthMetric.heart);
  if (heart.isNotEmpty) {
    var minBpm = heart.first.value;
    var maxBpm = heart.first.value;
    for (final sample in heart) {
      if (sample.value < minBpm) minBpm = sample.value;
      if (sample.value > maxBpm) maxBpm = sample.value;
    }
    if (maxBpm >= 100 || (maxBpm - minBpm) >= 20) {
      boost += 1.2;
    } else if (maxBpm >= 90 || (maxBpm - minBpm) >= 12) {
      boost += 0.6;
    }
  }
  final stress = health.samplesDuring(item, Es100HealthMetric.stress);
  if (stress.any((sample) => sample.value >= 70)) {
    boost += 0.5;
  }
  return boost;
}

String highlightEntryKey(DailyHighlightEntry entry) {
  final seg = entry.segmentId?.trim() ?? '';
  if (seg.isNotEmpty) return '${entry.conversation.id}:$seg';
  final quote = entry.quote?.trim() ?? '';
  if (quote.isNotEmpty) return '${entry.conversation.id}:${quote.hashCode}';
  return entry.conversation.id;
}

({List<DailyHighlightEntry> items, int totalCandidates}) rankHighlightCandidates(
  List<DailyHighlightEntry> candidates, {
  required Set<String> dismissedIds,
  required Es100HealthController health,
  int limit = kMaxYesterdayHighlights,
}) {
  final byId = <String, DailyHighlightEntry>{};
  for (final entry in candidates) {
    final id = entry.conversation.id;
    if (id.isEmpty || dismissedIds.contains(id)) continue;
    byId.putIfAbsent(highlightEntryKey(entry), () => entry);
  }
  final deduped = byId.values.toList();
  final totalCandidates = deduped.length;

  final scored = <({DailyHighlightEntry entry, double score})>[
    for (final entry in deduped)
      (
        entry: entry,
        score: (entry.score > 0 ? entry.score : _clientBaseScore(entry.conversation)) +
            _biometricBoost(entry.conversation, health),
      ),
  ];

  scored.sort((a, b) {
    final cmp = b.score.compareTo(a.score);
    if (cmp != 0) return cmp;
    return b.entry.conversation.occurredAt.compareTo(a.entry.conversation.occurredAt);
  });

  final capped = scored.take(max(1, limit)).map((row) {
    final e = row.entry;
    return DailyHighlightEntry(
      conversation: e.conversation,
      quote: e.quote,
      reason: e.reason,
      segmentId: e.segmentId,
      segmentStart: e.segmentStart,
      segmentEnd: e.segmentEnd,
      score: row.score,
      socialAngle: e.socialAngle,
      suggestedFormat: e.suggestedFormat,
    );
  }).toList();

  return (items: capped, totalCandidates: totalCandidates);
}

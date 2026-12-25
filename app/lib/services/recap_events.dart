import 'dart:async';

import 'package:omi/backend/http/api/users.dart' show RegenerateDailySummaryResult, regenerateDailySummary;
import 'package:omi/backend/schema/daily_summary.dart';

/// Recap changes that happen outside the surface showing recaps: a recap deleted from Activity, a
/// daily-summary notification arriving while the app is in the foreground, or an in-flight
/// regeneration that outlives a detail route being popped.
final _deleted = StreamController<String>.broadcast();
final _arrived = StreamController<void>.broadcast();
final _updated = StreamController<DailySummary>.broadcast();
final _regenChanges = StreamController<String>.broadcast();

final _regeneratingIds = <String>{};
final _inFlightRegens = <String, Future<RegenerateDailySummaryResult>>{};

Stream<String> get recapDeletions => _deleted.stream;
Stream<void> get recapArrivals => _arrived.stream;
Stream<DailySummary> get recapUpdates => _updated.stream;
Stream<String> get recapRegeneratingChanges => _regenChanges.stream;

bool isRecapRegenerating(String summaryId) => _regeneratingIds.contains(summaryId);

void announceRecapDeleted(String summaryId) => _deleted.add(summaryId);
void announceRecapArrived() => _arrived.add(null);
void announceRecapUpdated(DailySummary summary) => _updated.add(summary);

/// Starts or reuses an in-flight regeneration for [summaryId].
///
/// Running the HTTP call here instead of inside `DailySummaryDetailPage` keeps
/// the loading indicator alive and broadcasts the updated summary to Home and
/// any reopened detail page even if the user navigates away mid-request.
Future<RegenerateDailySummaryResult> startRecapRegeneration(
  String summaryId, {
  Future<RegenerateDailySummaryResult> Function(String summaryId)? runner,
}) {
  final existing = _inFlightRegens[summaryId];
  if (existing != null) return existing;

  _regeneratingIds.add(summaryId);
  _regenChanges.add(summaryId);

  final execute = runner ?? regenerateDailySummary;
  late final Future<RegenerateDailySummaryResult> future;
  future = (() async {
    try {
      final result = await execute(summaryId);
      if (result.success && result.summary != null) {
        _updated.add(result.summary!);
      }
      return result;
    } finally {
      _regeneratingIds.remove(summaryId);
      _inFlightRegens.remove(summaryId);
      _regenChanges.add(summaryId);
    }
  })();

  _inFlightRegens[summaryId] = future;
  return future;
}

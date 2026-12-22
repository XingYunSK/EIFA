import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/utils/enums.dart';

void main() {
  group('ServerConversation.displayTiming', () {
    final t0 = DateTime.utc(2026, 12, 22, 6, 44, 0);
    final tLaterStart = DateTime.utc(2026, 12, 22, 6, 53, 0);
    final tEnd = DateTime.utc(2026, 12, 22, 8, 19, 0);

    ServerConversation makeChunk({
      required String id,
      required DateTime startedAt,
      required DateTime finishedAt,
      int? es100StartedAtSec,
    }) {
      return ServerConversation(
        id: id,
        createdAt: startedAt,
        startedAt: startedAt,
        finishedAt: finishedAt,
        structured: Structured('Title $id', ''),
        source: ConversationSource.es100,
        externalIntegration: es100StartedAtSec == null
            ? null
            : ConversationExternalData(
                text: '',
                es100RecordingId: 'rec-1',
                es100RecordingStartedAt: es100StartedAtSec,
              ),
      );
    }

    test('timeline and detail header agree when es100RecordingStart is later than first chapter', () {
      final ch1 = makeChunk(
        id: 'c1',
        startedAt: t0,
        finishedAt: t0.add(const Duration(minutes: 14, seconds: 44)),
        es100StartedAtSec: tLaterStart.millisecondsSinceEpoch ~/ 1000,
      );
      final ch2 = makeChunk(
        id: 'c2',
        startedAt: t0.add(const Duration(minutes: 20)),
        finishedAt: tEnd,
        es100StartedAtSec: tLaterStart.millisecondsSinceEpoch ~/ 1000,
      );
      final chapters = [ch1, ch2];

      final timeline = ch1.displayTiming(es100Chapters: chapters, preferEs100Start: true);
      final detail = ch1.displayTiming(es100Chapters: chapters);

      expect(timeline.start, t0);
      expect(detail.start, t0);
      expect(timeline.durationSeconds, tEnd.difference(t0).inSeconds);
      expect(detail.durationSeconds, timeline.durationSeconds);
    });

    test('single chapter opened without group uses its own occurredAt and duration', () {
      final ch2 = makeChunk(
        id: 'c2',
        startedAt: t0.add(const Duration(minutes: 20)),
        finishedAt: t0.add(const Duration(minutes: 39, seconds: 43)),
        es100StartedAtSec: t0.millisecondsSinceEpoch ~/ 1000,
      );

      final detail = ch2.displayTiming();
      expect(detail.start, t0.add(const Duration(minutes: 20)));
      expect(detail.durationSeconds, 19 * 60 + 43);
    });
  });
}

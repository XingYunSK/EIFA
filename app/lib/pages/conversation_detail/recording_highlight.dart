import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/transcript_segment.dart';

({TranscriptSegment segment, String reason})? selectRecordingHighlight(ServerConversation conversation,
    {double? preferredOffset}) {
  final segments = {
    for (final segment in conversation.transcriptSegments)
      if (segment.start.isFinite &&
          segment.end.isFinite &&
          segment.start >= 0 &&
          segment.end > segment.start &&
          segment.text.trim().isNotEmpty)
        segment.id: segment,
  };
  final candidates = <({TranscriptSegment segment, String reason})>[];
  for (final claim in conversation.structured.noteClaims) {
    for (final evidence in claim.evidenceSources ?? const []) {
      if (evidence.sourceKind != 'speech') continue;
      final segment = segments[evidence.sourceRef];
      if (segment != null) candidates.add((segment: segment, reason: claim.text.trim()));
    }
  }
  for (final section in conversation.structured.sections) {
    for (final id in section.sourceSegmentIds ?? const <String>[]) {
      final segment = segments[id];
      if (segment != null) candidates.add((segment: segment, reason: section.heading.trim()));
    }
  }
  if (preferredOffset != null) {
    final matching = candidates
        .where((candidate) => candidate.segment.start <= preferredOffset && preferredOffset < candidate.segment.end)
        .firstOrNull;
    if (matching != null) return matching;
  }
  return candidates.firstOrNull;
}

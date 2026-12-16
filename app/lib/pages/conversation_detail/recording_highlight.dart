import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/transcript_segment.dart';

const _fillerUtterances = <String>{
  'ok',
  'okay',
  'k',
  'kk',
  'yeah',
  'yea',
  'yes',
  'yep',
  'yup',
  'no',
  'nope',
  'nah',
  'uh',
  'um',
  'uhhuh',
  'hmm',
  'mhm',
  'sure',
  'right',
  'alright',
  'thanks',
  'thankyou',
  'cool',
  'nice',
  'great',
  'gotit',
  '嗯',
  '嗯嗯',
  '哦',
  '喔',
  '啊',
  '好',
  '好的',
  '好吧',
  '对',
  '对的',
  '是的',
  '是',
  '行',
  '没问题',
  '谢谢',
  '哈哈',
};

bool _isCjkCodeUnit(int code) =>
    (code >= 0x4E00 && code <= 0x9FFF) ||
    (code >= 0x3400 && code <= 0x4DBF) ||
    (code >= 0x3040 && code <= 0x30FF) ||
    (code >= 0xAC00 && code <= 0xD7AF);

bool isFillerHighlightText(String text) {
  final buffer = StringBuffer();
  var hasCjk = false;
  for (final rune in text.toLowerCase().runes) {
    final isCjk = _isCjkCodeUnit(rune);
    final isAsciiAlphaNum = (rune >= 0x30 && rune <= 0x39) || (rune >= 0x61 && rune <= 0x7A);
    if (isCjk || isAsciiAlphaNum) {
      if (isCjk) hasCjk = true;
      buffer.writeCharCode(rune);
    }
  }
  final normalized = buffer.toString();
  if (normalized.isEmpty) return true;
  if (_fillerUtterances.contains(normalized)) return true;
  return hasCjk ? normalized.length <= 2 : normalized.length <= 4;
}

(String, Object?) _speakerKey(TranscriptSegment segment) {
  if (segment.isUser) return ('user', null);
  if (segment.speaker != null && segment.speaker!.trim().isNotEmpty) {
    return ('label', segment.speaker!.trim());
  }
  return ('id', segment.speakerId);
}

String _appendQuote(String quote, String piece) {
  final separator = _isCjkCodeUnit(quote.runes.last) || _isCjkCodeUnit(piece.runes.first) ? '' : ' ';
  return '$quote$separator$piece';
}

TranscriptSegment _segmentWithText(
  TranscriptSegment base,
  String text, {
  double? end,
}) =>
    TranscriptSegment(
      id: base.id,
      text: text,
      originalText: base.originalText,
      speaker: base.speaker,
      speakerId: base.speakerId,
      isUser: base.isUser,
      personId: base.personId,
      start: base.start,
      end: end ?? base.end,
      translations: base.translations,
      speechProfileProcessed: base.speechProfileProcessed,
      sttProvider: base.sttProvider,
      speakerLabelSource: base.speakerLabelSource,
    );

({TranscriptSegment segment, List<String> segmentIds}) _stitchSegments(
  List<TranscriptSegment> ordered,
  List<int> seedIndices, {
  double maxGapSeconds = 2.5,
  int minChars = 18,
  int maxChars = 220,
}) {
  final sorted = seedIndices.toSet().toList()..sort();
  final startIdx = sorted.first;
  var endIdx = startIdx;
  final first = ordered[startIdx];
  final speaker = _speakerKey(first);
  final ids = <String>{first.id};
  var quote = first.text.trim();

  bool append(int idx) {
    if (idx != endIdx + 1 || ids.length >= 8) return false;
    final next = ordered[idx];
    final prev = ordered[endIdx];
    if (next.id.isEmpty ||
        ids.contains(next.id) ||
        _speakerKey(next) != speaker ||
        next.start - prev.end > maxGapSeconds) {
      return false;
    }
    final candidate = _appendQuote(quote, next.text.trim());
    if (candidate.length > maxChars) return false;
    ids.add(next.id);
    quote = candidate;
    endIdx = idx;
    return true;
  }

  for (final idx in sorted.skip(1)) {
    if (!append(idx)) break;
  }
  while (quote.length < minChars && endIdx + 1 < ordered.length) {
    if (!append(endIdx + 1)) break;
  }

  return (
    segment:
        endIdx == startIdx && quote == first.text ? first : _segmentWithText(first, quote, end: ordered[endIdx].end),
    segmentIds: List.unmodifiable(ids),
  );
}

double _distanceToSpan(double offset, double start, double end) {
  if (offset >= start && offset < end) return 0.0;
  if (offset < start) return start - offset;
  return offset - end;
}

typedef RecordingHighlight = ({
  TranscriptSegment segment,
  List<String> segmentIds,
  String reason,
  String? quote,
  bool fromClaim,
});

int _candidateRichness(({RecordingHighlight value, bool explicit, bool filler}) candidate) {
  var score = candidate.value.fromClaim ? 1000 : 0;
  final reasonLength = candidate.value.reason.trim().runes.length;
  if (reasonLength > 0) {
    score += 100 + (reasonLength > 120 ? 120 : reasonLength);
  }
  return score;
}

RecordingHighlight? selectRecordingHighlight(
  ServerConversation conversation, {
  double? preferredOffset,
  double peakToleranceSeconds = 20.0,
}) {
  final ordered = <TranscriptSegment>[
    for (final segment in conversation.transcriptSegments)
      if (segment.start.isFinite &&
          segment.end.isFinite &&
          segment.start >= 0 &&
          segment.end > segment.start &&
          segment.text.trim().isNotEmpty)
        segment,
  ];
  if (ordered.isEmpty) return null;

  final indexById = <String, int>{
    for (var i = 0; i < ordered.length; i++)
      if (ordered[i].id.isNotEmpty) ordered[i].id: i,
  };

  final candidates = <({RecordingHighlight value, bool explicit, bool filler})>[];
  final seenKeys = <String>{};

  void addCandidate(RecordingHighlight value, {required bool explicit}) {
    final key = '${value.segment.id}:${value.segment.text}';
    if (!seenKeys.add(key)) return;
    candidates.add((value: value, explicit: explicit, filler: isFillerHighlightText(value.segment.text)));
  }

  final structured = conversation.structured;
  final explicitQuote = structured.highlightQuote?.trim() ?? '';
  final explicitReason = structured.highlightReason?.trim() ?? '';
  final explicitIndices = <int>[
    for (final id in structured.highlightSegmentIds)
      if (indexById[id] case final idx?) idx,
  ];
  if (explicitIndices.isNotEmpty) {
    final stitched = _stitchSegments(ordered, explicitIndices);
    addCandidate(
      (
        segment: stitched.segment,
        segmentIds: stitched.segmentIds,
        reason: explicitReason,
        quote: explicitQuote.isNotEmpty ? explicitQuote : null,
        fromClaim: false,
      ),
      explicit: true,
    );
  }

  for (final claim in structured.noteClaims) {
    for (final evidence in claim.evidenceSources ?? const []) {
      if (evidence.sourceKind != 'speech') continue;
      final idx = indexById[evidence.sourceRef];
      if (idx == null) continue;
      final stitched = _stitchSegments(ordered, [idx]);
      addCandidate(
        (
          segment: stitched.segment,
          segmentIds: stitched.segmentIds,
          reason: claim.text.trim(),
          quote: null,
          fromClaim: true,
        ),
        explicit: false,
      );
    }
  }

  for (final section in structured.sections) {
    for (final id in section.sourceSegmentIds ?? const <String>[]) {
      final idx = indexById[id];
      if (idx == null) continue;
      final stitched = _stitchSegments(ordered, [idx]);
      addCandidate(
        (
          segment: stitched.segment,
          segmentIds: stitched.segmentIds,
          reason: section.heading.trim(),
          quote: null,
          fromClaim: false,
        ),
        explicit: false,
      );
    }
  }

  if (candidates.isEmpty) return null;

  RecordingHighlight finalize(RecordingHighlight chosen, {required bool isExplicit}) {
    if (isExplicit || explicitQuote.isEmpty) return chosen;
    return (
      segment: chosen.segment,
      segmentIds: chosen.segmentIds,
      reason: explicitReason.isNotEmpty ? explicitReason : chosen.reason,
      quote: explicitQuote,
      fromClaim: chosen.fromClaim,
    );
  }

  final nonFillers = candidates.where((c) => !c.filler).toList();
  final pool = nonFillers.isNotEmpty ? nonFillers : candidates;

  if (preferredOffset != null && preferredOffset.isFinite) {
    final exact = pool
        .where((c) => c.value.segment.start <= preferredOffset && preferredOffset < c.value.segment.end)
        .firstOrNull;
    if (exact != null) return finalize(exact.value, isExplicit: exact.explicit);

    ({RecordingHighlight value, bool explicit, double distance})? closest;
    for (final c in pool) {
      final dist = _distanceToSpan(preferredOffset, c.value.segment.start, c.value.segment.end);
      if (dist <= peakToleranceSeconds && (closest == null || dist < closest.distance)) {
        closest = (value: c.value, explicit: c.explicit, distance: dist);
      }
    }
    if (closest != null) return finalize(closest.value, isExplicit: closest.explicit);
  }

  final explicit = pool.where((c) => c.explicit).firstOrNull;
  if (explicit != null) return explicit.value;

  var best = pool.first;
  var bestScore = _candidateRichness(best);
  for (final candidate in pool.skip(1)) {
    final score = _candidateRichness(candidate);
    if (score > bestScore) {
      best = candidate;
      bestScore = score;
    }
  }
  return finalize(best.value, isExplicit: best.explicit);
}

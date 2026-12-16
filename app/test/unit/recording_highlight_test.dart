import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/structured.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';

ServerConversation _conversation({
  required Structured structured,
  required List<TranscriptSegment> segments,
}) {
  final now = DateTime.utc(2026, 12, 10, 12, 0);
  return ServerConversation(
    id: 'conv-1',
    createdAt: now,
    startedAt: now,
    finishedAt: now.add(const Duration(minutes: 5)),
    structured: structured,
    transcriptSegments: segments,
  );
}

TranscriptSegment _seg(
  String id,
  String text, {
  required double start,
  required double end,
  String speaker = 'SPEAKER_00',
  bool isUser = true,
}) =>
    TranscriptSegment(
      id: id,
      text: text,
      speaker: speaker,
      isUser: isUser,
      personId: null,
      start: start,
      end: end,
      translations: const [],
    );

void main() {
  group('selectRecordingHighlight', () {
    test('prefers explicit highlight fields over claims and sections', () {
      final conv = _conversation(
        structured: Structured.fromJson({
          'title': 'Sync',
          'overview': 'Weekly review.',
          'salience': 'highlight',
          'highlight_quote': 'We are shipping the beta tomorrow morning.',
          'highlight_segment_ids': ['s2'],
          'highlight_reason': 'Decisive launch commitment.',
          'note_claims': [
            {
              'target': 'overview',
              'text': 'Opening greeting',
              'evidence_ids': ['s1'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e1', 'source_kind': 'speech', 'source_ref': 's1'},
              ],
            },
          ],
        }),
        segments: [
          _seg('s1', 'Thanks everyone for joining the weekly sync today.', start: 0.0, end: 3.0),
          _seg('s2', 'We are shipping the beta tomorrow morning.', start: 15.0, end: 18.0),
        ],
      );

      final result = selectRecordingHighlight(conv);
      expect(result, isNotNull);
      expect(result!.segment.id, 's2');
      expect(result.segment.text, 'We are shipping the beta tomorrow morning.');
      expect(result.quote, 'We are shipping the beta tomorrow morning.');
      expect(result.reason, 'Decisive launch commitment.');
    });

    test('matches heart-rate peak within +-20s tolerance when not strictly inside segment', () {
      final conv = _conversation(
        structured: Structured.fromJson({
          'title': 'Design critique',
          'overview': 'Debated architecture.',
          'salience': 'highlight',
          'note_claims': [
            {
              'target': 'overview',
              'text': 'Intro point',
              'evidence_ids': ['s1'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e1', 'source_kind': 'speech', 'source_ref': 's1'},
              ],
            },
            {
              'target': 'overview',
              'text': 'Crucial architecture pivot',
              'evidence_ids': ['s2'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e2', 'source_kind': 'speech', 'source_ref': 's2'},
              ],
            },
          ],
        }),
        segments: [
          _seg('s1', 'Let us walk through the current schedule first.', start: 5.0, end: 9.0),
          _seg('s2', 'Switching to local-first sync eliminates every timeout.', start: 60.0, end: 66.0),
        ],
      );

      // Peak happens 8s after s2 ended (still well within 20s tolerance).
      final result = selectRecordingHighlight(conv, preferredOffset: 74.0);
      expect(result, isNotNull);
      expect(result!.segment.id, 's2');
      expect(result.reason, 'Crucial architecture pivot');
      expect(result.fromClaim, isTrue);
    });

    test('skips filler backchannels and stitches short adjacent same-speaker turns', () {
      final conv = _conversation(
        structured: Structured.fromJson({
          'title': 'Plan',
          'overview': 'Next steps.',
          'salience': 'highlight',
          'note_claims': [
            {
              'target': 'overview',
              'text': 'Filler',
              'evidence_ids': ['s1'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e1', 'source_kind': 'speech', 'source_ref': 's1'},
              ],
            },
            {
              'target': 'overview',
              'text': 'Confirmed Q3 goal',
              'evidence_ids': ['s2'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e2', 'source_kind': 'speech', 'source_ref': 's2'},
              ],
            },
          ],
        }),
        segments: [
          _seg('s1', '嗯', start: 0.0, end: 1.0),
          _seg('s2', '我决定下周上线', start: 3.0, end: 4.5, speaker: 'SPEAKER_01', isUser: false),
          _seg('s3', '并且同步发布新版高光卡片。', start: 5.0, end: 7.0, speaker: 'SPEAKER_01', isUser: false),
        ],
      );

      final result = selectRecordingHighlight(conv);
      expect(result, isNotNull);
      expect(result!.segment.id, 's2');
      expect(result.segment.end, 7.0);
      expect(result.segment.text, '我决定下周上线并且同步发布新版高光卡片。');
      expect(result.reason, 'Confirmed Q3 goal');
      expect(result.fromClaim, isTrue);
    });

    test('prefers richer noteClaim over short opening claim and section heading on legacy notes', () {
      final conv = _conversation(
        structured: Structured.fromJson({
          'title': 'Finance check-in',
          'overview': 'Confirmed shareholder loan accounting.',
          'salience': 'highlight',
          'sections': [
            {
              'heading': '开场',
              'body_markdown': '- 问候',
              'source_segment_ids': ['s1'],
            },
          ],
          'note_claims': [
            {
              'target': 'overview',
              'text': '开场寒暄',
              'evidence_ids': ['s1'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e1', 'source_kind': 'speech', 'source_ref': 's1'},
              ],
            },
            {
              'target': 'overview',
              'text': '对话中明确，股东从个人银行卡转入公司的款项应备注为“股东借款”。',
              'evidence_ids': ['s2'],
              'provenance': 'said',
              'evidence_sources': [
                {'id': 'e2', 'source_kind': 'speech', 'source_ref': 's2'},
              ],
            },
          ],
        }),
        segments: [
          _seg('s1', '啊喂，你好，今天方便聊吗？', start: 0.0, end: 2.0),
          _seg('s2', '那个个人卡转进来的款，备注一下股东借款。', start: 10.0, end: 15.0, speaker: 'SPEAKER_01', isUser: false),
        ],
      );

      final result = selectRecordingHighlight(conv);
      expect(result, isNotNull);
      expect(result!.segment.id, 's2');
      expect(result.fromClaim, isTrue);
      expect(result.reason, '对话中明确，股东从个人银行卡转入公司的款项应备注为“股东借款”。');
      expect(result.quote, isNull);
    });

    test('attaches explicit highlightQuote even when highlightSegmentIds is absent', () {
      final conv = _conversation(
        structured: Structured.fromJson({
          'title': 'Compliance sync',
          'overview': 'FCC certification is still underway.',
          'salience': 'highlight',
          'highlight_quote': 'FCC 等认证仍在办理中，质量管理认证已具备。',
          'highlight_reason': '明确了当前认证进度与待完成项。',
          'sections': [
            {
              'heading': '认证进展',
              'body_markdown': '- FCC 办理中',
              'source_segment_ids': ['s1'],
            },
          ],
        }),
        segments: [
          _seg('s1', 'ＦＣＣ啊这种，我们目前还在做。ＯＫ', start: 5.0, end: 9.0),
        ],
      );

      final result = selectRecordingHighlight(conv);
      expect(result, isNotNull);
      expect(result!.segment.id, 's1');
      expect(result.quote, 'FCC 等认证仍在办理中，质量管理认证已具备。');
      expect(result.reason, '明确了当前认证进度与待完成项。');
    });
  });
}

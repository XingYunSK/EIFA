"""Unit tests for long-recording Map-Reduce notes, CJK word counts, sync retries, and adaptive daily summary depth."""

from unittest.mock import MagicMock, patch

from tests.unit.test_daily_summary_zero_coordinate_locations import _Convo, _configure, ext  # noqa: F401
from utils.llm.conversation_notes_prompts import conversation_note_density
from utils.llm.conversation_processing import _split_capture_evidence_chunks
from utils.llm.notes_output_contract import body_words
from utils.sync import processing_hold


def test_body_words_counts_cjk_bullets_accurately_and_preserves_english():
    en_sections = [{'body_markdown': "- Shipped v2 pricing model.\n- Followed up with Alice's team."}]
    assert body_words(en_sections) == 11

    zh_sections = [{'body_markdown': '- 今天在漕河泾参加了出海圆桌论坛，五位创始人分享了海外冷启动和达人投放经验。'}]
    # Previously regex counted this entire CJK sentence as 1 word!
    assert body_words(zh_sections) >= 15


def test_processing_hold_content_snapshot_counts_cjk_words():
    row = {
        'sync_content_revision': 3,
        'transcript_segments': [
            {'text': '我们今天重点讨论了AI录音手环的海外增长策略以及明年一季度的达人投放排期安排。', 'start': 0, 'end': 30}
        ],
    }
    snap = processing_hold.content_snapshot(row)
    assert snap['words'] >= 15


def test_conversation_note_density_has_long_recording_tier():
    assert '4-6 sections' in conversation_note_density(3000, rich=False)
    long_prompt = conversation_note_density(6000, rich=False)
    assert '6-10 sections' in long_prompt
    assert '750 words' in long_prompt


def test_split_capture_evidence_chunks_handles_short_and_long_transcripts():
    short_ctx = 'META\nFULL TRANSCRIPT\n[s1 0] 短对话测试内容。'
    header, chunks = _split_capture_evidence_chunks(short_ctx)
    assert header == 'META\n'
    assert len(chunks) == 1

    # Build ~5,000 CJK words (~10,000 CJK chars) across many lines.
    lines = [f'[s{i:04d} 0] ' + ('这是峰会圆桌讨论海外增长与达人投放策略的记录。' * 4) for i in range(120)]
    long_ctx = 'HEADER\nFULL TRANSCRIPT\n' + '\n'.join(lines)
    header2, chunks2 = _split_capture_evidence_chunks(long_ctx, max_chunk_words=1500)
    assert header2 == 'HEADER\n'
    assert len(chunks2) >= 3
    # Every original line appears intact across chunks.
    assert '\n'.join(chunks2).count('[s0000 0]') == 1
    assert '\n'.join(chunks2).count('[s0119 0]') == 1


def test_reprocess_merged_conversations_retries_once_then_marks_retryable():
    from utils.sync import pipeline

    response = {'_merged': {'conv-1': 'zh'}, 'updated_memories': {'conv-1'}}
    with (
        patch.object(pipeline.processing_hold, 'scheduling_enabled', return_value=False),
        patch('config.sync_reprocess.coalesce_enabled', return_value=False),
        patch('config.demand_processing.enabled', return_value=False),
        patch.object(pipeline, '_reprocess_conversation_after_update', side_effect=RuntimeError('llm timeout')) as mock_reproc,
        patch.object(pipeline.conversations_db, 'update_conversation') as mock_update,
    ):
        pipeline._reprocess_merged_conversations('u1', response)

    assert mock_reproc.call_count == 2
    mock_update.assert_called_once_with('u1', 'conv-1', {'summary_retryable': True})


def test_reprocess_merged_conversations_succeeds_on_second_attempt():
    from utils.sync import pipeline

    response = {'_merged': {'conv-2': 'zh'}, 'updated_memories': {'conv-2'}}
    with (
        patch.object(pipeline.processing_hold, 'scheduling_enabled', return_value=False),
        patch('config.sync_reprocess.coalesce_enabled', return_value=False),
        patch('config.demand_processing.enabled', return_value=False),
        patch.object(pipeline, '_reprocess_conversation_after_update', side_effect=[RuntimeError('blip'), None]) as mock_reproc,
        patch.object(pipeline.conversations_db, 'update_conversation') as mock_update,
    ):
        pipeline._reprocess_merged_conversations('u1', response)

    assert mock_reproc.call_count == 2
    mock_update.assert_not_called()


def test_daily_summary_auto_selects_rich_brief_for_heavy_days(ext):  # noqa: F811
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'Asia/Shanghai', 'language': 'zh-CN', 'daily_summary_depth': None}
    )
    heavy = _Convo('conv-heavy')
    heavy.structured = type(
        '_S',
        (),
        {'title': '漕河泾出海峰会与圆桌', 'overview': '内容摘要' * 700},
    )()

    ext.generate_comprehensive_daily_summary('u-auto', [heavy], '2026-12-18')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert '5-7 thematic highlights' in prompt
    assert '70-110 Chinese chars' in prompt

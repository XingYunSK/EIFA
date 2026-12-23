from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from config.summary_templates import builtin_summary_template, builtin_summary_template_records
from models.app import App
from models.conversation import Conversation, ConversationSource
from models.structured import Structured
from models.transcript_segment import TranscriptSegment
from utils.conversations import transcript_for_llm


def test_builtin_summary_templates_have_16_rich_valid_apps():
    records = builtin_summary_template_records()
    assert len(records) == 16
    ids = [r['id'] for r in records]
    assert len(ids) == len(set(ids))

    legacy_ids = {
        'omi-summary-meeting-notes',
        'omi-summary-investor-conversation',
        'omi-summary-user-interview',
        'omi-summary-content-brief',
        'omi-summary-daily-review',
    }
    assert legacy_ids.issubset(set(ids))

    for record in records:
        app = App(**record)
        assert app.id == record['id']
        assert app.official is True
        assert 'memories' in app.capabilities
        assert len(app.memory_prompt) >= 250
        assert '中文粗体规范' in app.memory_prompt
        assert '- [ ]' in app.memory_prompt

    meeting = builtin_summary_template('omi-summary-meeting-notes')
    assert meeting is not None
    assert '### [开始–结束]' in meeting['memory_prompt']
    assert meeting['is_popular'] is True


def test_format_timestamped_transcript_single_and_multi_chapter(monkeypatch):
    monkeypatch.setattr(transcript_for_llm, 'get_user_name', lambda uid, use_default=False: 'Alice')

    t0 = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)
    c1 = Conversation(
        id='ch-1',
        created_at=t0,
        started_at=t0,
        finished_at=t0 + timedelta(minutes=15),
        source=ConversationSource.es100,
        structured=Structured(title='渠道讨论', overview=''),
        transcript_segments=[
            TranscriptSegment(id='s1', text='先看抖音渠道表现', speaker='SPEAKER_00', start=12.0, end=20.0, is_user=True),
            TranscriptSegment(id='s2', text='播放量几十万', speaker='SPEAKER_01', start=75.0, end=85.0, is_user=False),
        ],
    )
    single_text, single_speakers = transcript_for_llm.format_timestamped_transcript_for_app('u1', c1)
    assert '[00:12 Alice] 先看抖音渠道表现' in single_text
    assert '[01:15 ' in single_text
    assert '播放量几十万' in single_text
    assert single_speakers

    c2 = Conversation(
        id='ch-2',
        created_at=t0 + timedelta(minutes=50),
        started_at=t0 + timedelta(minutes=50),
        finished_at=t0 + timedelta(minutes=70),
        source=ConversationSource.es100,
        structured=Structured(title='商务条款', overview=''),
        transcript_segments=[
            TranscriptSegment(id='s3', text='合作佣金待定', speaker='SPEAKER_01', start=600.0, end=660.0, is_user=False),
        ],
    )
    multi_text, _ = transcript_for_llm.format_timestamped_transcript_for_app(
        'u1', c1, sibling_conversations=[c2, c1]
    )
    assert '=== 章节 1/2 · 渠道讨论 (00:00:00–00:01:25) ===' in multi_text
    assert '=== 章节 2/2 · 商务条款 (00:50:00–01:01:00) ===' in multi_text
    assert '[00:00:12 Alice] 先看抖音渠道表现' in multi_text
    assert '[01:00:00 ' in multi_text
    assert '合作佣金待定' in multi_text


def test_load_es100_recording_chapters_filters_and_sorts(monkeypatch):
    from routers import conversations as conv_router

    t0 = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)
    rec_id = 'abc' * 21 + 'a'
    base_conv = Conversation(
        id='c-2',
        created_at=t0 + timedelta(minutes=20),
        started_at=t0 + timedelta(minutes=20),
        finished_at=t0 + timedelta(minutes=30),
        source=ConversationSource.es100,
        external_data={'es100_recording_id': rec_id},
        structured=Structured(title='Part 2', overview=''),
    )
    fake_rows = [
        {
            'id': 'c-2',
            'source': 'es100',
            'external_data': {'es100_recording_id': rec_id},
            'started_at': t0 + timedelta(minutes=20),
            'created_at': t0 + timedelta(minutes=20),
        },
        {
            'id': 'c-1',
            'source': 'es100',
            'external_data': {'es100_recording_id': rec_id},
            'started_at': t0,
            'created_at': t0,
        },
        {
            'id': 'other',
            'source': 'es100',
            'external_data': {'es100_recording_id': 'different'},
            'started_at': t0 + timedelta(minutes=10),
            'created_at': t0 + timedelta(minutes=10),
        },
    ]

    monkeypatch.setattr(conv_router.conversations_db, 'get_conversations', lambda *args, **kwargs: fake_rows)
    monkeypatch.setattr(
        conv_router,
        'deserialize_conversation',
        lambda row: SimpleNamespace(
            id=row['id'],
            started_at=row['started_at'],
            created_at=row['created_at'],
            external_data=row['external_data'],
            source=ConversationSource.es100,
        ),
    )

    chapters = conv_router._load_es100_recording_chapters('u1', base_conv)
    assert chapters is not None
    assert [c.id for c in chapters] == ['c-1', 'c-2']

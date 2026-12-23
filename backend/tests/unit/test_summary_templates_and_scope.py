from concurrent.futures import Future
from contextlib import nullcontext
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from config.summary_templates import builtin_summary_template, builtin_summary_template_records
from models.app import App
from models.conversation import Conversation, ConversationSource
from models.other import Person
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
    people = [Person(id='p1', name='Alice')]
    c1 = Conversation(
        id='ch-1',
        created_at=t0,
        started_at=t0,
        finished_at=t0 + timedelta(minutes=15),
        source=ConversationSource.es100,
        structured=Structured(title='渠道讨论', overview=''),
        transcript_segments=[
            TranscriptSegment(
                id='s1', text='先看抖音渠道表现', speaker='SPEAKER_00', start=12.0, end=20.0, is_user=False, person_id='p1'
            ),
            TranscriptSegment(id='s2', text='播放量几十万', speaker='SPEAKER_01', start=75.0, end=85.0, is_user=False),
        ],
    )
    single_text, single_speakers = transcript_for_llm.format_timestamped_transcript_for_app('u1', c1, people=people)
    assert '[00:12 Alice] 先看抖音渠道表现' in single_text
    assert '[01:15 spk_c1] 播放量几十万' in single_text
    assert single_speakers.get('c0') == 'Alice'

    # Unverified is_user=True without voiceprint/person_id must stay spk_* instead of guessing owner name.
    unverified_conv = Conversation(
        id='ch-u',
        created_at=t0,
        started_at=t0,
        finished_at=t0 + timedelta(minutes=5),
        source=ConversationSource.es100,
        structured=Structured(title='未验证', overview=''),
        transcript_segments=[
            TranscriptSegment(id='su', text='测试句子', speaker='SPEAKER_00', start=5.0, end=10.0, is_user=True),
        ],
    )
    unverified_text, _ = transcript_for_llm.format_timestamped_transcript_for_app('u1', unverified_conv)
    assert '[00:05 spk_' in unverified_text
    assert 'Alice' not in unverified_text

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
        'u1', c1, people=people, sibling_conversations=[c2, c1]
    )
    assert '=== 章节 1/2 · 渠道讨论 (00:00:00–00:01:25) ===' in multi_text
    assert '=== 章节 2/2 · 商务条款 (00:50:00–01:01:00) ===' in multi_text
    assert '[00:00:12 Alice] 先看抖音渠道表现' in multi_text
    assert '[01:00:00 ' in multi_text
    assert '合作佣金待定' in multi_text


def test_trigger_conversation_apps_passes_timestamped_multi_chapter_context(monkeypatch):
    from utils.conversations import process_conversation as pc

    t0 = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)
    c1 = Conversation(
        id='ch-1',
        created_at=t0,
        started_at=t0,
        finished_at=t0 + timedelta(minutes=15),
        source=ConversationSource.es100,
        language='zh',
        structured=Structured(title='渠道讨论', overview=''),
        transcript_segments=[
            TranscriptSegment(id='s1', text='先看抖音渠道表现', speaker='SPEAKER_00', start=12.0, end=20.0, is_user=False),
        ],
    )
    c2 = Conversation(
        id='ch-2',
        created_at=t0 + timedelta(minutes=50),
        started_at=t0 + timedelta(minutes=50),
        finished_at=t0 + timedelta(minutes=70),
        source=ConversationSource.es100,
        language='zh',
        structured=Structured(title='商务条款', overview=''),
        transcript_segments=[
            TranscriptSegment(id='s3', text='合作佣金待定', speaker='SPEAKER_01', start=600.0, end=660.0, is_user=False),
        ],
    )
    meeting_record = builtin_summary_template('omi-summary-meeting-notes')
    assert meeting_record is not None
    app = App(**meeting_record)

    captured_prefixes = []
    monkeypatch.setattr(transcript_for_llm, 'get_user_name', lambda uid, use_default=False: 'Alice')
    monkeypatch.setattr(pc, 'get_available_apps', lambda *_args: [app])
    monkeypatch.setattr(pc, 'track_usage', lambda *_args: nullcontext())
    monkeypatch.setattr(pc.notification_db, 'get_user_time_zone', lambda *_args: 'Asia/Shanghai')
    monkeypatch.setattr(pc, 'conversation_known_spellings', lambda *_args: '')
    monkeypatch.setattr(pc, 'rich_roster_inputs', lambda *_args: (None, False))

    def fake_get_app_result(*_args, **kwargs):
        captured_prefixes.append(kwargs.get('prompt_prefix'))
        return '## 会议结论\n\n测试纪要'

    monkeypatch.setattr(pc, 'get_app_result', fake_get_app_result)

    def inline(_executor, fn, *args):
        future = Future()
        try:
            future.set_result(fn(*args))
        except Exception as error:
            future.set_exception(error)
        return future

    monkeypatch.setattr(pc, 'submit_with_context', inline)

    ok = pc.trigger_conversation_apps(
        'u1',
        c1,
        is_reprocess=True,
        app_id=app.id,
        explicit_app=app,
        language_code='zh',
        app_context_conversations=[c2, c1],
    )
    assert ok is True
    assert len(captured_prefixes) == 1
    prefix = captured_prefixes[0]
    assert prefix is not None
    assert '=== 章节 1/2 · 渠道讨论' in prefix.context
    assert '=== 章节 2/2 · 商务条款' in prefix.context
    assert '[00:00:12' in prefix.context
    assert '[01:00:00' in prefix.context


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


def test_reprocess_route_binds_to_reprocess_conversation_with_scope_param():
    from routers import conversations as conv_router

    matches = [
        route
        for route in conv_router.router.routes
        if getattr(route, 'path', None) == '/v1/conversations/{conversation_id}/reprocess'
    ]
    assert len(matches) == 1
    route = matches[0]
    assert route.endpoint is conv_router.reprocess_conversation
    query_names = {p.name for p in route.dependant.query_params}
    assert {'app_id', 'source', 'scope'}.issubset(query_names)
    assert route.dependant.body_params == []


def test_cn_template_reprocess_skips_redundant_notes_and_memory_extraction(monkeypatch):
    from models.conversation import ConversationStatus
    from utils.conversations import process_conversation as pc

    monkeypatch.setenv('HOLLAMUSE_CN_RELEASE', 'true')
    t0 = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)
    conv = Conversation(
        id='conv-cn-1',
        created_at=t0,
        started_at=t0,
        finished_at=t0 + timedelta(minutes=15),
        source=ConversationSource.es100,
        status=ConversationStatus.completed,
        discarded=False,
        language='zh',
        structured=Structured(title='原有标题', overview='已有核心纪要内容'),
        transcript_segments=[
            TranscriptSegment(id='s1', text='测试内容', speaker='SPEAKER_00', start=0.0, end=5.0, is_user=False),
        ],
    )
    meeting_record = builtin_summary_template('omi-summary-meeting-notes')
    assert meeting_record is not None
    app = App(**meeting_record)

    called_trigger_apps = []
    monkeypatch.setattr(
        pc,
        '_get_structured',
        lambda *_args, **_kwargs: (_ for _ in ()).throw(AssertionError('_get_structured should be skipped')),
    )
    monkeypatch.setattr(
        pc,
        '_extract_memories',
        lambda *_args, **_kwargs: (_ for _ in ()).throw(AssertionError('_extract_memories should be skipped')),
    )
    monkeypatch.setattr(pc, 'resolve_speakers_for_processing', lambda *_args, **_kwargs: False)
    monkeypatch.setattr(pc.users_db, 'get_people_by_ids', lambda *_args, **_kwargs: [])
    monkeypatch.setattr(pc.lifecycle_service, 'persist_processed_conversation', lambda *_args, **_kwargs: True)
    monkeypatch.setattr(pc.conversations_db, 'update_conversation', lambda *_args, **_kwargs: True)
    monkeypatch.setattr(pc, 'save_structured_vector', lambda *_args, **_kwargs: None)
    monkeypatch.setattr(pc, 'submit_with_context', lambda *_args, **_kwargs: None)
    monkeypatch.setattr(
        pc,
        'trigger_conversation_apps',
        lambda *args, **kwargs: called_trigger_apps.append(kwargs.get('app_id')) or True,
    )

    result = pc.process_conversation(
        'u1',
        'zh',
        conv,
        trigger=pc.ProcessingTrigger.USER_REPROCESS,
        app_id=app.id,
        explicit_app=app,
    )
    assert result.structured.overview == '已有核心纪要内容'
    assert called_trigger_apps == [app.id]

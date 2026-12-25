"""Tests for highlight extraction fields, highlight ranking/stitching, and /v1/conversations/highlights."""

import os
from datetime import datetime, timedelta, timezone
from enum import Enum
from pathlib import Path
from types import ModuleType
from unittest.mock import MagicMock, patch

os.environ.setdefault('ENCRYPTION_SECRET', 'omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv')

import pytest  # noqa: E402
from fastapi import HTTPException  # noqa: E402

from models.structured import Structured  # noqa: E402
from models.structured_extraction import (  # noqa: E402
    AgentNotesSubmission,
    RichStructuredExtraction,
    StructuredExtraction,
)
from testing.import_isolation import AutoMockModule, load_module_fresh, stub_modules  # noqa: E402
from utils.conversations import highlights as hl  # noqa: E402
from utils.llm.notes_agent_prompt import SUBMIT_SCHEMA  # noqa: E402
from utils.llm.notes_output import NotesOutput  # noqa: E402
from utils.llm.notes_output_contract import enforce_output_contract  # noqa: E402

_BACKEND = Path(__file__).resolve().parents[2]


def _base_note(**extra):
    return {
        'title': 'Product sync',
        'overview': 'Aligned on launch milestones.',
        'emoji': '🚀',
        'category': 'work',
        **extra,
    }


def test_structured_omits_unset_highlight_fields():
    plain = Structured(title='Sync', overview='Notes')
    dumped = plain.model_dump()
    assert 'highlight_quote' not in dumped
    assert 'highlight_segment_ids' not in dumped
    assert 'highlight_reason' not in dumped

    rich = Structured(
        title='Sync',
        overview='Notes',
        highlight_quote='Let us ship this on Friday.',
        highlight_segment_ids=['s1'],
        highlight_reason='Finalized the launch date.',
    )
    rich_dump = rich.model_dump()
    assert rich_dump['highlight_quote'] == 'Let us ship this on Friday.'
    assert rich_dump['highlight_segment_ids'] == ['s1']
    assert rich_dump['highlight_reason'] == 'Finalized the launch date.'


@pytest.mark.parametrize('model', [RichStructuredExtraction, AgentNotesSubmission, NotesOutput])
def test_notes_schemas_parse_and_sanitize_highlight_fields(model):
    parsed = model.model_validate(
        _base_note(
            salience='highlight',
            highlight_quote='   ' + ('A' * 350) + '   ',
            highlight_segment_ids=['s1', '', 's1', 42, 's2'],
            highlight_reason='  Key turning point in the roadmap.  ',
        )
    )
    structured = parsed.to_structured()
    assert structured.salience == 'highlight'
    assert len(structured.highlight_quote) == 280
    assert structured.highlight_segment_ids == ['s1', 's2']
    assert structured.highlight_reason == 'Key turning point in the roadmap.'


def test_one_shot_base_extraction_keeps_highlight_fields_absent():
    for field_name in ('highlight_quote', 'highlight_segment_ids', 'highlight_reason'):
        assert field_name not in StructuredExtraction.model_fields


def test_agent_submit_schema_exposes_optional_highlight_fields():
    props = SUBMIT_SCHEMA['function']['parameters']['properties']
    required = set(SUBMIT_SCHEMA['function']['parameters']['required'])
    for field_name in ('highlight_quote', 'highlight_segment_ids', 'highlight_reason'):
        assert field_name in props
        assert field_name not in required


def test_enforce_output_contract_prunes_invalid_highlight_segment_ids():
    structured = Structured(
        title='Roadmap chat',
        overview='Discussed Q2.',
        sections=[],
        highlight_quote='We should launch in April.',
        highlight_segment_ids=['seg-1', 'hallucinated-99'],
        highlight_reason='Committed to April release.',
    )
    check = enforce_output_contract(
        structured,
        transcript_words=50,
        transcript_segment_ids=['seg-1', 'seg-2'],
    )
    assert structured.highlight_segment_ids == ['seg-1']
    assert 'citations_filtered' in check.repairs


def test_select_highlight_evidence_skips_fillers_and_stitches_short_turns():
    conv = {
        'id': 'c1',
        'transcript_segments': [
            {'id': 's1', 'text': '嗯', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 1.0},
            {'id': 's2', 'text': '我确定下周发布', 'speaker': 'SPEAKER_01', 'is_user': False, 'start': 2.0, 'end': 3.5},
            {
                'id': 's3',
                'text': '把所有测试补齐后再上线。',
                'speaker': 'SPEAKER_01',
                'is_user': False,
                'start': 4.0,
                'end': 6.0,
            },
        ],
        'structured': {
            'title': 'Release',
            'overview': 'Ship plan.',
            'note_claims': [
                {
                    'text': 'Ack',
                    'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's1'}],
                },
                {
                    'text': 'Launch decision',
                    'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's2'}],
                },
            ],
        },
    }
    evidence = hl.select_highlight_evidence(conv)
    assert evidence is not None
    assert evidence['segment_id'] == 's2'
    assert evidence['segment_ids'] == ['s2', 's3']
    assert evidence['quote'] == '我确定下周发布把所有测试补齐后再上线。'
    assert evidence['reason'] == 'Launch decision'


def test_select_highlight_evidence_prefers_explicit_llm_highlight():
    conv = {
        'id': 'c2',
        'transcript_segments': [
            {'id': 's1', 'text': 'First point in meeting.', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 3.0},
            {'id': 's2', 'text': 'That decision changes our whole year.', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 10.0, 'end': 14.0},
        ],
        'structured': {
            'title': 'Strategy',
            'overview': 'Yearly strategy.',
            'highlight_quote': 'That decision changes our whole year.',
            'highlight_segment_ids': ['s2'],
            'highlight_reason': 'Captures the key strategic pivot.',
            'note_claims': [
                {'text': 'Opening point', 'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's1'}]},
            ],
        },
    }
    evidence = hl.select_highlight_evidence(conv)
    assert evidence is not None
    assert evidence['segment_id'] == 's2'
    assert evidence['quote'] == 'That decision changes our whole year.'
    assert evidence['reason'] == 'Captures the key strategic pivot.'


def test_get_daily_highlights_ranks_caps_and_fetches_photos_only_for_top_k():
    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    end = datetime(2026, 12, 11, 0, 0, tzinfo=timezone.utc)

    def make_conv(cid, *, hour=10, salience='highlight', starred=False, locked=False, discarded=False, has_photos=False):
        ts = datetime(2026, 12, 10, hour, 0, tzinfo=timezone.utc)
        return {
            'id': cid,
            'created_at': ts,
            'started_at': ts,
            'finished_at': ts + timedelta(minutes=10),
            'status': 'completed',
            'discarded': discarded,
            'deleted': False,
            'is_locked': locked,
            'starred': starred,
            'has_photos': has_photos,
            'structured': {
                'title': f'Title {cid}',
                'overview': f'Overview {cid}',
                'salience': salience,
                'sections': [{'heading': 'H', 'body_markdown': '- detail', 'source_segment_ids': ['s1']}],
            },
            'transcript_segments': [
                {'id': 's1', 'text': 'This is a meaningful sentence from yesterday.', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 4.0},
            ],
        }

    rows = [
        make_conv('c-locked', locked=True, starred=True),
        make_conv('c-bg', salience='background', starred=True),
        make_conv('c-out-of-window', hour=0) | {'started_at': end, 'created_at': end},
        make_conv('c-plain-1', hour=9, salience='highlight'),
        make_conv('c-plain-2', hour=11, salience='highlight'),
        make_conv('c-starred', hour=8, salience='highlight', starred=True, has_photos=True),
    ]
    photo_calls = []

    def fake_photos(_uid, cid):
        photo_calls.append(cid)
        return [{'id': 'p1', 'base64': 'abc', 'discarded': False}]

    with patch.object(hl.conversations_db, 'get_conversations_without_photos', return_value=rows), patch.object(
        hl.conversations_db, 'get_conversation_photos', side_effect=fake_photos
    ):
        result = hl.get_daily_highlights('u1', start_date=start, end_date=end, limit=2)

    assert result['total_candidates'] == 3
    ids = [item['conversation_id'] for item in result['highlights']]
    assert ids == ['c-starred', 'c-plain-2']
    # Only c-starred (Top-2 and has_photos != False) should trigger a photo read.
    assert photo_calls == ['c-starred']
    assert len(result['highlights'][0]['conversation']['photos']) == 1


@pytest.fixture(scope='module')
def conv_router():
    firebase_auth_stub = ModuleType('firebase_admin.auth')
    firebase_auth_stub.InvalidIdTokenError = type('InvalidIdTokenError', (Exception,), {})

    endpoints_stub = ModuleType('utils.other.endpoints')
    endpoints_stub.get_current_user_uid = lambda: 'test-uid'
    endpoints_stub.with_rate_limit = lambda dep, _policy: dep
    endpoints_stub.get_user = MagicMock()
    endpoints_stub.timeit = lambda fn: fn

    class _MemorySystem(str, Enum):
        LEGACY = 'legacy'
        CANONICAL = 'canonical'

    memory_pkg = ModuleType('utils.memory')
    memory_pkg.__path__ = []
    memory_service_stub = ModuleType('utils.memory.memory_service')
    memory_service_stub.MemoryService = MagicMock()
    memory_system_stub = ModuleType('utils.memory.memory_system')
    memory_system_stub.MemorySystem = _MemorySystem
    canonical_activation_stub = ModuleType('utils.memory.canonical_activation')
    canonical_activation_stub.canonical_write_enabled = MagicMock(return_value=False)
    retraction_scope_stub = ModuleType('utils.memory.retraction_scope')
    retraction_scope_stub.retraction_can_be_skipped = MagicMock(return_value=False)
    canonical_adapter_stub = ModuleType('utils.memory.canonical_memory_adapter')
    canonical_adapter_stub.ConversationReplacementConflictError = type(
        'ConversationReplacementConflictError', (RuntimeError,), {}
    )

    request_validation_stub = ModuleType('utils.request_validation')
    request_validation_stub.PositiveLimit = int
    request_validation_stub.NonNegativeOffset = int

    stubs = {
        'ulid': AutoMockModule('ulid'),
        'pinecone': AutoMockModule('pinecone'),
        'typesense': AutoMockModule('typesense'),
        'firebase_admin': AutoMockModule('firebase_admin'),
        'firebase_admin.messaging': AutoMockModule('firebase_admin.messaging'),
        'firebase_admin.auth': firebase_auth_stub,
        'firebase_admin.credentials': AutoMockModule('firebase_admin.credentials'),
        'firebase_admin.firestore': AutoMockModule('firebase_admin.firestore'),
        'google.cloud.firestore': AutoMockModule('google.cloud.firestore'),
        'google.cloud.firestore_v1': AutoMockModule('google.cloud.firestore_v1'),
        'database._client': AutoMockModule('database._client'),
        'database.redis_db': AutoMockModule('database.redis_db'),
        'database.conversations': AutoMockModule('database.conversations'),
        'database.memories': AutoMockModule('database.memories'),
        'database.hidden_noise_counts': AutoMockModule('database.hidden_noise_counts'),
        'database.action_items': AutoMockModule('database.action_items'),
        'database.users': AutoMockModule('database.users'),
        'database.vector_db': AutoMockModule('database.vector_db'),
        'database.conversation_scan': AutoMockModule('database.conversation_scan'),
        'database.conversation_tombstones': AutoMockModule('database.conversation_tombstones'),
        'database.recording_sessions': AutoMockModule('database.recording_sessions'),
        'database.legal_holds': AutoMockModule('database.legal_holds'),
        'database.account_deletion_marker': AutoMockModule('database.account_deletion_marker'),
        'database.firestore_read_metrics': AutoMockModule('database.firestore_read_metrics'),
        'utils.other.endpoints': endpoints_stub,
        'utils.other.storage': AutoMockModule('utils.other.storage'),
        'utils.memory': memory_pkg,
        'utils.memory.memory_service': memory_service_stub,
        'utils.memory.memory_system': memory_system_stub,
        'utils.memory.canonical_activation': canonical_activation_stub,
        'utils.memory.retraction_scope': retraction_scope_stub,
        'utils.memory.canonical_memory_adapter': canonical_adapter_stub,
        'utils.request_validation': request_validation_stub,
        'utils.conversations.factory': AutoMockModule('utils.conversations.factory'),
        'utils.conversations.render': AutoMockModule('utils.conversations.render'),
        'utils.conversations.process_conversation': AutoMockModule('utils.conversations.process_conversation'),
        'utils.conversations.search': AutoMockModule('utils.conversations.search'),
        'utils.conversations.mcp_transcript_search': AutoMockModule('utils.conversations.mcp_transcript_search'),
        'utils.conversations.calendar_linking': AutoMockModule('utils.conversations.calendar_linking'),
        'utils.conversations.calendar_utils': AutoMockModule('utils.conversations.calendar_utils'),
        'utils.conversations.location': AutoMockModule('utils.conversations.location'),
        'utils.conversations.analytics': AutoMockModule('utils.conversations.analytics'),
        'utils.conversations.lifecycle': AutoMockModule('utils.conversations.lifecycle'),
        'utils.conversations.share_email': AutoMockModule('utils.conversations.share_email'),
        'utils.episodes.finalize': AutoMockModule('utils.episodes.finalize'),
        'utils.llm.conversation_processing': AutoMockModule('utils.llm.conversation_processing'),
        'utils.speaker_identification': AutoMockModule('utils.speaker_identification'),
        'utils.app_integrations': AutoMockModule('utils.app_integrations'),
        'utils.retrieval.tools.calendar_tools': AutoMockModule('utils.retrieval.tools.calendar_tools'),
        'utils.retrieval.tools.google_utils': AutoMockModule('utils.retrieval.tools.google_utils'),
        'utils.screen_frames': AutoMockModule('utils.screen_frames'),
        'utils.screen_frames.store': AutoMockModule('utils.screen_frames.store'),
        'utils.list_version_check': AutoMockModule('utils.list_version_check'),
    }
    with stub_modules(stubs):
        yield load_module_fresh('routers.conversations', _BACKEND / 'routers' / 'conversations.py')


def test_highlights_route_rejects_invalid_and_overlong_windows(conv_router):
    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    with pytest.raises(HTTPException) as exc_inverted:
        conv_router.get_conversation_highlights(
            start_date=start,
            end_date=start,
            limit=5,
            uid='u1',
        )
    assert exc_inverted.value.status_code == 400

    with pytest.raises(HTTPException) as exc_wide:
        conv_router.get_conversation_highlights(
            start_date=start,
            end_date=start + timedelta(days=8),
            limit=5,
            uid='u1',
        )
    assert exc_wide.value.status_code == 400


def test_highlights_route_returns_expected_payload(conv_router):
    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    end = datetime(2026, 12, 11, 0, 0, tzinfo=timezone.utc)
    payload = {'highlights': [], 'total_candidates': 0, 'truncated': False, 'resolved_date': None, 'is_fallback': False}
    with patch.object(conv_router, 'get_daily_highlights', return_value=payload) as getter:
        res = conv_router.get_conversation_highlights(
            start_date=start,
            end_date=end,
            limit=5,
            fallback_days=14,
            tz_offset_minutes=480,
            uid='u1',
        )
    assert res == payload
    assert getter.call_args.kwargs['start_date'] == start
    assert getter.call_args.kwargs['end_date'] == end
    assert getter.call_args.kwargs['limit'] == 5
    assert getter.call_args.kwargs['fallback_days'] == 14
    assert getter.call_args.kwargs['tz_offset_minutes'] == 480


def test_get_daily_highlights_falls_back_to_most_recent_active_day():
    # Local timezone UTC+8: yesterday is 2026-12-11 [2026-12-10 16:00Z, 2026-12-11 16:00Z).
    start_utc = datetime(2026, 12, 10, 16, 0, tzinfo=timezone.utc)
    end_utc = datetime(2026, 12, 11, 16, 0, tzinfo=timezone.utc)

    def make_conv(cid: str, ts_utc: datetime, *, has_notes: bool = True, discarded: bool = False):
        return {
            'id': cid,
            'created_at': ts_utc,
            'started_at': ts_utc,
            'finished_at': ts_utc + timedelta(minutes=8),
            'status': 'completed',
            'discarded': discarded,
            'deleted': False,
            'is_locked': False,
            'starred': False,
            'has_photos': False,
            'structured': {
                'title': f'Note {cid}',
                'overview': f'Overview {cid}' if has_notes else '',
                'sections': [{'heading': 'H', 'body_markdown': '- d', 'source_segment_ids': ['s1']}] if has_notes else [],
            },
            'transcript_segments': [
                {'id': 's1', 'text': f'Key moment in {cid} worth remembering.', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 4.0},
            ],
        }

    rows = [
        # Today (2026-12-12 00:55+08) -> must never leak into yesterday/recent recap.
        make_conv('c-today', datetime(2026, 12, 11, 16, 55, tzinfo=timezone.utc), has_notes=True),
        # 2026-12-09 without overview/sections -> ineligible.
        make_conv('c-dec9-empty', datetime(2026, 12, 9, 8, 0, tzinfo=timezone.utc), has_notes=False),
        # 2026-12-08 with rich notes -> should be chosen as the single latest active day!
        make_conv('c-dec8-a', datetime(2026, 12, 8, 7, 0, tzinfo=timezone.utc), has_notes=True),
        make_conv('c-dec8-b', datetime(2026, 12, 8, 10, 0, tzinfo=timezone.utc), has_notes=True),
        # 2026-12-06 with rich notes -> older day, must NOT be mixed into 2026-12-08 results.
        make_conv('c-dec6', datetime(2026, 12, 6, 4, 0, tzinfo=timezone.utc), has_notes=True),
    ]

    with patch.object(hl.conversations_db, 'get_conversations_without_photos', return_value=rows):
        result = hl.get_daily_highlights(
            'u1',
            start_date=start_utc,
            end_date=end_utc,
            limit=5,
            fallback_days=14,
            tz_offset_minutes=480,
        )

    assert result['is_fallback'] is True
    assert result['resolved_date'] == '2026-12-08'
    assert result['total_candidates'] == 2
    assert [item['conversation_id'] for item in result['highlights']] == ['c-dec8-b', 'c-dec8-a']


def test_select_highlight_evidence_prefers_richer_claim_over_short_opener_and_section():
    conv = {
        'id': 'c-legacy',
        'transcript_segments': [
            {'id': 's1', 'text': '啊喂，你好，今天聊一下。', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 2.0},
            {
                'id': 's2',
                'text': '那个个人卡转进来的款，备注一下股东借款。',
                'speaker': 'SPEAKER_01',
                'is_user': False,
                'start': 12.0,
                'end': 16.0,
            },
        ],
        'structured': {
            'title': '财务沟通',
            'overview': '确认了股东借款备注口径。',
            'salience': 'highlight',
            'sections': [{'heading': '开场', 'body_markdown': '- 寒暄', 'source_segment_ids': ['s1']}],
            'note_claims': [
                {'text': '开场寒暄', 'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's1'}]},
                {
                    'text': '对话中明确，股东从个人银行卡转入公司的款项应备注为“股东借款”。',
                    'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's2'}],
                },
            ],
        },
    }
    evidence = hl.select_highlight_evidence(conv)
    assert evidence is not None
    assert evidence['segment_id'] == 's2'
    assert evidence['reason'] == '对话中明确，股东从个人银行卡转入公司的款项应备注为“股东借款”。'


def test_get_daily_highlights_returns_ai_first_quote_for_legacy_notes():
    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    end = datetime(2026, 12, 11, 0, 0, tzinfo=timezone.utc)
    ts = datetime(2026, 12, 10, 10, 0, tzinfo=timezone.utc)
    legacy_conv = {
        'id': 'c-legacy-api',
        'created_at': ts,
        'started_at': ts,
        'finished_at': ts + timedelta(minutes=6),
        'status': 'completed',
        'discarded': False,
        'deleted': False,
        'is_locked': False,
        'starred': False,
        'has_photos': False,
        'structured': {
            'title': 'FCC 认证同步',
            'overview': '认证工作仍在进行，质量管理等认证已具备，FCC 等认证仍在办理。',
            'salience': 'highlight',
            'sections': [{'heading': '认证进展', 'body_markdown': '- FCC 办理中', 'source_segment_ids': ['s1']}],
        },
        'transcript_segments': [
            {
                'id': 's1',
                'text': 'ＦＣＣ啊这种，我们目前还在做。ＯＫ',
                'speaker': 'SPEAKER_00',
                'is_user': True,
                'start': 5.0,
                'end': 9.0,
            },
        ],
    }

    with patch.object(hl.conversations_db, 'get_conversations_without_photos', return_value=[legacy_conv]):
        result = hl.get_daily_highlights('u1', start_date=start, end_date=end, limit=5)

    assert len(result['highlights']) == 1
    item = result['highlights'][0]
    assert item['quote'] == '认证工作仍在进行，质量管理等认证已具备，FCC 等认证仍在办理。'
    assert item['reason'] == 'ＦＣＣ啊这种，我们目前还在做。ＯＫ'
    assert item['segment_id'] == 's1'


def test_get_daily_highlights_expands_multiple_moments_from_single_rich_conversation():
    start_utc = datetime(2026, 12, 10, 16, 0, tzinfo=timezone.utc)
    end_utc = datetime(2026, 12, 11, 16, 0, tzinfo=timezone.utc)
    ts = datetime(2026, 12, 9, 8, 0, tzinfo=timezone.utc)
    rich_conv = {
        'id': 'c-dec9-rich',
        'created_at': ts,
        'started_at': ts,
        'finished_at': ts + timedelta(minutes=60),
        'status': 'completed',
        'discarded': False,
        'deleted': False,
        'is_locked': False,
        'starred': True,
        'has_photos': False,
        'structured': {
            'title': '创业交流',
            'overview': '讨论了记录到变现的闭环。',
            'salience': 'highlight',
            'sections': [
                {'heading': '商业闭环', 'body_markdown': '- 账号运营与IP建设', 'source_segment_ids': ['s1']},
                {'heading': '渠道合作', 'body_markdown': '- 探讨垂类创作者合作模式', 'source_segment_ids': ['s2']},
            ],
            'note_claims': [
                {'text': '持续关联长期经历才能形成壁垒。', 'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's1'}]},
                {'text': '垂类创作者工具需要贴合真实工作流。', 'evidence_sources': [{'source_kind': 'speech', 'source_ref': 's2'}]},
            ],
        },
        'transcript_segments': [
            {'id': 's1', 'text': '持续关联长期经历并服务账号运营才有机会。', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 10.0, 'end': 18.0},
            {'id': 's2', 'text': '垂类创作者其实更看重一键成稿与排期协同。', 'speaker': 'SPEAKER_01', 'is_user': False, 'start': 120.0, 'end': 130.0},
        ],
    }

    with patch.object(hl.conversations_db, 'get_conversations_without_photos', return_value=[rich_conv]):
        result = hl.get_daily_highlights(
            'u1',
            start_date=start_utc,
            end_date=end_utc,
            limit=5,
            fallback_days=14,
            tz_offset_minutes=480,
        )

    assert result['resolved_date'] == '2026-12-09'
    assert len(result['highlights']) == 2
    assert {item['segment_id'] for item in result['highlights']} == {'s1', 's2'}
    assert result['highlights'][0]['quote'] != result['highlights'][1]['quote']


def test_meta_summary_detection_and_markdown_cleanup():
    from utils.llm.highlight_distillation import is_meta_summary_text, needs_highlight_distillation

    assert is_meta_summary_text('讨论了一种由销售团队寻找商家的运营方式。')
    assert is_meta_summary_text('本次对话主要围绕认证推进。')
    assert is_meta_summary_text('Discussed Q4 pricing changes.')
    assert not is_meta_summary_text('参数开场留存28%；痛点开场留存54%，前30秒只讲痛点。')

    conv = {
        'id': 'c-meta',
        'structured': {'title': 'T', 'overview': '讨论了午饭外卖。'},
        'transcript_segments': [{'id': 's1', 'text': '原声内容在这里。'}],
    }
    assert needs_highlight_distillation(conv, '讨论了午饭外卖。', '原声内容在这里。') is True

    sharp_conv = {
        'id': 'c-sharp',
        'structured': {
            'title': 'T',
            'highlight_quote': '前30秒只讲痛点画面，留存从28%升到54%。',
            'highlight_reason': '写带货脚本可直接套用，参数延后到45秒后。',
        },
        'transcript_segments': [{'id': 's1', 'text': '我们测了两条素材。'}],
    }
    assert needs_highlight_distillation(sharp_conv) is False

    cleaned = hl._clean_highlight_fallback_text('- **核心结论**：先讲痛点\n  - 留存提升至 54%')
    assert '- ' not in cleaned
    assert '**' not in cleaned
    assert '核心结论：先讲痛点；留存提升至 54%' == cleaned


def test_candidate_richness_rewards_numbers_and_decisions_over_meta_length():
    meta_long = {
        'source': 'claim',
        'reason': '讨论了一种由销售团队寻找商家进行店铺合作运营的常见方式并且进行了初步背景交流。',
        'quote': '嗯就是大概这样。',
    }
    concrete = {
        'source': 'claim',
        'reason': '痛点开场留存54%、私信31条，决定前30秒不讲参数。',
        'quote': '留存拉到54%，私信31条。',
    }
    assert hl._candidate_richness(concrete) > hl._candidate_richness(meta_long)


def test_distill_highlights_batch_prunes_bad_ids_caches_and_fails_open():
    import json
    from types import SimpleNamespace
    from utils.llm import highlight_distillation as hd

    hd._DISTILL_CACHE.clear()
    conv = {
        'id': 'c-distill-1',
        'structured': {'title': '短视频复盘', 'overview': '讨论了测试视频表现。'},
        'transcript_segments': [
            {'id': 'v1', 'text': 'A版留存28%，私信6条。', 'start': 5.0, 'end': 10.0},
            {'id': 'v2', 'text': 'B版放痛点留存54%，私信31条。', 'start': 11.0, 'end': 18.0},
        ],
    }
    calls = {'n': 0}

    class FakeLLM:
        def invoke(self, _prompt):
            calls['n'] += 1
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'highlights': [
                            {
                                'conversation_id': 'c-distill-1',
                                'social_worthy': True,
                                'highlight_quote': '前三秒不讲参数：留存从28%拉到54%，私信从6条到31条',
                                'highlight_reason': '开头甩出数据反差，拆解痛点画面为何胜过念参数，适合投放人评论。',
                                'highlight_segment_ids': ['v1', 'hallucinated-id', 'v2'],
                                'social_angle': 'case_study',
                                'suggested_format': 'spoken',
                                'usefulness_score': 5,
                            }
                        ]
                    },
                    ensure_ascii=False,
                )
            )

    llm = FakeLLM()
    first = hd.distill_highlights_batch([conv], llm=llm)
    assert calls['n'] == 1
    assert first['c-distill-1'].highlight_segment_ids == ['v1', 'v2']
    assert first['c-distill-1'].social_angle == 'case_study'
    assert first['c-distill-1'].suggested_format == 'spoken'
    assert first['c-distill-1'].social_worthy is True
    assert first['c-distill-1'].usefulness_score == 5

    # Cache hit skips LLM call.
    second = hd.distill_highlights_batch([conv], llm=llm)
    assert calls['n'] == 1
    assert second['c-distill-1'].highlight_quote == first['c-distill-1'].highlight_quote

    # force_refresh bypasses cache.
    hd.distill_highlights_batch([conv], llm=llm, force_refresh=True)
    assert calls['n'] == 2

    # Failing LLM fails open and records fallback telemetry.
    class FailingLLM:
        def invoke(self, _prompt):
            raise TimeoutError('simulated timeout')

    hd._DISTILL_CACHE.clear()
    with patch.object(hd, 'record_fallback') as rec:
        failed = hd.distill_highlights_batch([conv], llm=FailingLLM())
    assert failed == {}
    assert rec.called


def test_get_daily_highlights_enriches_reranks_and_filters_unpublishable_admin():
    from utils.llm.highlight_distillation import DistilledHighlight

    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    end = datetime(2026, 12, 11, 0, 0, tzinfo=timezone.utc)
    ts = datetime(2026, 12, 10, 9, 0, tzinfo=timezone.utc)

    c1 = {
        'id': 'c-admin',
        'created_at': ts,
        'started_at': ts,
        'finished_at': ts + timedelta(minutes=15),
        'status': 'completed',
        'discarded': False,
        'deleted': False,
        'is_locked': False,
        'starred': False,
        'has_photos': False,
        'structured': {
            'title': '报销与报修',
            'overview': '讨论了三张打车发票报销和投影仪报修。',
            'salience': 'highlight',
            'sections': [],
        },
        'transcript_segments': [
            {'id': 'a1', 'text': '打车发票记得贴报销单交财务。', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 1.0, 'end': 4.0},
        ],
    }
    c2 = {
        'id': 'c-social-hook',
        'created_at': ts,
        'started_at': ts,
        'finished_at': ts + timedelta(minutes=5),
        'status': 'completed',
        'discarded': False,
        'deleted': False,
        'is_locked': False,
        'starred': False,
        'has_photos': False,
        'structured': {
            'title': '认证避坑',
            'overview': '本次对话讨论了认证进度。',
            'salience': 'highlight',
            'sections': [],
        },
        'transcript_segments': [
            {'id': 'b1', 'text': '嗯喂听得见吗', 'speaker': 'SPEAKER_00', 'is_user': True, 'start': 0.0, 'end': 2.0},
            {'id': 'b2', 'text': '有ISO9001也不代表能发往欧美，无线认证最快四周。', 'speaker': 'SPEAKER_01', 'is_user': False, 'start': 12.0, 'end': 18.0},
        ],
    }

    fake_distilled = {
        'c-admin': DistilledHighlight(
            conversation_id='c-admin',
            highlight_quote='',
            highlight_reason='',
            highlight_segment_ids=[],
            social_angle='pain_point',
            suggested_format='quote',
            social_worthy=False,
            usefulness_score=1,
        ),
        'c-social-hook': DistilledHighlight(
            conversation_id='c-social-hook',
            highlight_quote='有ISO9001，不等于产品能发往美国和欧洲',
            highlight_reason='用认证认知反差钩人，拆解FCC/CE出海合规坑，适合硬件创业者避雷。',
            highlight_segment_ids=['b2'],
            social_angle='pain_point',
            suggested_format='xiaohongshu',
            social_worthy=True,
            usefulness_score=4,
        ),
    }

    with patch.object(hl.conversations_db, 'get_conversations_without_photos', return_value=[c1, c2]), patch.object(
        hl, 'distill_highlights_batch', return_value=fake_distilled
    ):
        result = hl.get_daily_highlights(
            'u1', start_date=start, end_date=end, limit=5, use_llm_distillation=True
        )

    assert [row['conversation_id'] for row in result['highlights']] == ['c-social-hook']
    top = result['highlights'][0]
    assert top['quote'] == '有ISO9001，不等于产品能发往美国和欧洲'
    assert top['reason'] == '用认证认知反差钩人，拆解FCC/CE出海合规坑，适合硬件创业者避雷。'
    assert top['social_angle'] == 'pain_point'
    assert top['suggested_format'] == 'xiaohongshu'
    assert top['segment_id'] == 'b2'
    assert top['segment_start'] == 12.0
    assert top['conversation']['structured']['highlight_quote'] == top['quote']


def test_highlights_route_forwards_force_refresh(conv_router):
    start = datetime(2026, 12, 10, 0, 0, tzinfo=timezone.utc)
    end = datetime(2026, 12, 11, 0, 0, tzinfo=timezone.utc)
    payload = {'highlights': [], 'total_candidates': 0, 'truncated': False, 'resolved_date': None, 'is_fallback': False}
    with patch.object(conv_router, 'get_daily_highlights', return_value=payload) as getter:
        conv_router.get_conversation_highlights(
            start_date=start,
            end_date=end,
            limit=5,
            fallback_days=14,
            tz_offset_minutes=480,
            force_refresh=True,
            uid='u1',
        )
    assert getter.call_args.kwargs['use_llm_distillation'] is True
    assert getter.call_args.kwargs['force_refresh'] is True

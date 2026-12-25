"""Unit tests for encrypted LLM Wiki persistence, incremental compilation, and distillation."""

from __future__ import annotations

import json
from contextlib import nullcontext
from copy import deepcopy
from types import SimpleNamespace
from typing import Any

import pytest

from database import wiki as wiki_db
from utils.wiki import compiler as wiki_compiler


class _FakeSnap:
    def __init__(self, doc_ref: _FakeDocRef, data: dict[str, Any] | None):
        self.reference = doc_ref
        self.id = doc_ref.id
        self._data = deepcopy(data)
        self.exists = data is not None

    def to_dict(self) -> dict[str, Any] | None:
        return deepcopy(self._data)


class _FakeQuery:
    def __init__(self, db: _FakeFirestore, path: tuple[str, ...], filters: list[tuple[str, Any]] | None = None, limit_val: int | None = None):
        self._db = db
        self._path = path
        self._filters = filters or []
        self._limit = limit_val

    def where(self, *, filter: Any) -> _FakeQuery:
        return _FakeQuery(
            self._db,
            self._path,
            [*self._filters, (filter.field_path, filter.value)],
            self._limit,
        )

    def limit(self, count: int) -> _FakeQuery:
        return _FakeQuery(self._db, self._path, self._filters, count)

    def stream(self):
        matches = []
        prefix_len = len(self._path)
        for path, data in list(self._db.rows.items()):
            if len(path) == prefix_len + 1 and path[:prefix_len] == self._path:
                if all(data.get(field) == val for field, val in self._filters):
                    matches.append(_FakeSnap(_FakeDocRef(self._db, path), data))
        if self._limit is not None:
            matches = matches[: self._limit]
        return iter(matches)


class _FakeCollection:
    def __init__(self, db: _FakeFirestore, path: tuple[str, ...]):
        self._db = db
        self._path = path

    def document(self, doc_id: str) -> _FakeDocRef:
        return _FakeDocRef(self._db, (*self._path, doc_id))

    def where(self, *, filter: Any) -> _FakeQuery:
        return _FakeQuery(self._db, self._path).where(filter=filter)

    def limit(self, count: int) -> _FakeQuery:
        return _FakeQuery(self._db, self._path, limit_val=count)

    def stream(self):
        return _FakeQuery(self._db, self._path).stream()


class _FakeDocRef:
    def __init__(self, db: _FakeFirestore, path: tuple[str, ...]):
        self._db = db
        self.path = path

    @property
    def id(self) -> str:
        return self.path[-1]

    def collection(self, name: str) -> _FakeCollection:
        return _FakeCollection(self._db, (*self.path, name))

    def get(self, transaction: _FakeTransaction | None = None) -> _FakeSnap:
        if transaction is not None and transaction.wrote:
            raise AssertionError('Read after write inside Firestore transaction')
        return _FakeSnap(self, self._db.rows.get(self.path))

    def set(self, data: dict[str, Any], *, merge: bool = False) -> None:
        if merge and self.path in self._db.rows:
            merged = deepcopy(self._db.rows[self.path])
            merged.update(deepcopy(data))
            self._db.rows[self.path] = merged
        else:
            self._db.rows[self.path] = deepcopy(data)

    def delete(self) -> None:
        self._db.rows.pop(self.path, None)


class _FakeTransaction:
    def __init__(self, db: _FakeFirestore):
        self._db = db
        self.wrote = False
        self._ops: list[tuple[tuple[str, ...], dict[str, Any]]] = []
        self._read_only = False
        self._max_attempts = 1
        self._id: bytes | None = None

    def _clean_up(self) -> None:
        self._id = None

    def _begin(self, retry_id: bytes | None = None) -> None:
        self._id = retry_id or b'fake-wiki-tx'

    def set(self, ref: _FakeDocRef, data: dict[str, Any]) -> None:
        self.wrote = True
        self._ops.append((ref.path, deepcopy(data)))

    def _commit(self) -> None:
        for path, data in self._ops:
            self._db.rows[path] = data
        self._ops.clear()

    def _rollback(self) -> None:
        self._ops.clear()


class _FakeFirestore:
    def __init__(self):
        self.rows: dict[tuple[str, ...], dict[str, Any]] = {}

    def collection(self, name: str) -> _FakeCollection:
        return _FakeCollection(self, (name,))

    def transaction(self) -> _FakeTransaction:
        return _FakeTransaction(self)


def _seed_conversation(db: _FakeFirestore, uid: str, cid: str, title: str, segments: list[tuple[str, str]]) -> None:
    db.rows[('users', uid, 'conversations', cid)] = {
        'id': cid,
        'status': 'completed',
        'created_at': '2026-12-10T10:00:00+00:00',
        'structured': {'title': title, 'overview': f'{title}概述'},
        'transcript_segments': [
            {'id': sid, 'speaker_id': 0, 'text': text, 'start': float(idx * 10), 'end': float(idx * 10 + 8)}
            for idx, (sid, text) in enumerate(segments)
        ],
    }


def test_wiki_db_encrypted_roundtrip_revisions_and_delete(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))

    page_id = wiki_db.wiki_page_id('手环')
    assert page_id == wiki_db.wiki_page_id(' 手环 ')

    v1 = wiki_db.save_page(
        'uid-1',
        page_id,
        {
            'title': '手环',
            'page_type': 'entity',
            'summary': '第一版概况',
            'content_md': '## 核心定位\n穿戴手环 [1]',
            'key_facts': ['成本约85元 [1]'],
            'methodology_points': ['先做100台小批验证'],
            'change_note': '初始建立',
            'citations': [{'conversation_id': 'c1', 'segment_ids': ['s1']}],
        },
        page_type='entity',
        linked_node_ids=['node-band'],
        source_count=1,
        firestore_client=db,
    )
    assert v1['version'] == 1
    assert 'encrypted_payload' in db.rows[('users', 'uid-1', 'wiki_pages', page_id)]
    assert 'content_md' not in db.rows[('users', 'uid-1', 'wiki_pages', page_id)]

    v2 = wiki_db.save_page(
        'uid-1',
        page_id,
        {
            'title': '手环',
            'page_type': 'entity',
            'summary': '第二版概况',
            'content_md': '## 核心定位\n穿戴手环更新 [1][2]',
            'key_facts': ['成本约85元 [1]', '起订量500台 [2]'],
            'methodology_points': ['先做100台小批验证'],
            'change_note': '补充起订量要求',
            'citations': [{'conversation_id': 'c1', 'segment_ids': ['s1', 's2']}],
        },
        page_type='entity',
        linked_node_ids=['node-band'],
        source_count=1,
        firestore_client=db,
    )
    assert v2['version'] == 2
    assert v2['key_facts'] == ['成本约85元 [1]', '起订量500台 [2]']

    revisions = wiki_db.list_revisions('uid-1', page_id, firestore_client=db)
    assert len(revisions) == 1
    assert revisions[0]['version'] == 1
    assert revisions[0]['change_note'] == '初始建立'

    listed = wiki_db.list_pages('uid-1', page_type='entity', firestore_client=db)
    assert len(listed) == 1
    assert listed[0]['id'] == page_id

    assert wiki_db.delete_page('uid-1', page_id, firestore_client=db) is True
    assert wiki_db.get_page('uid-1', page_id, firestore_client=db) is None
    assert wiki_db.list_revisions('uid-1', page_id, firestore_client=db) == []


def test_compile_topic_page_incremental_update_preserves_citations(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    uid = 'uid-1'
    _seed_conversation(
        db,
        uid,
        'conv-1',
        '硬件沟通',
        [('seg-1', '我们和供应商谈好了手环硬件成本八十五元，起订量五百台。')],
    )
    _seed_conversation(
        db,
        uid,
        'conv-2',
        '复盘会议',
        [('seg-2', '手环量产前必须先打样测试，再签正式采购协议。')],
    )

    graph_state = {
        'nodes': [
            {
                'id': 'node-band',
                'label': '手环',
                'node_type': 'thing',
                'conversation_sources': [{'conversation_id': 'conv-1', 'segment_ids': ['seg-1']}],
            }
        ],
        'edges': [],
    }
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: graph_state)
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)

    prompts: list[str] = []

    def fake_invoke(prompt: str):
        prompts.append(prompt)
        if len(prompts) == 1:
            payload = {
                'title': '手环',
                'page_type': 'entity',
                'summary': '硬件成本85元，起订量500台。',
                'content_md': '## 核心定位\n自研手环产品 [1]。',
                'key_facts': ['硬件成本85元 [1]'],
                'methodology_points': [],
                'change_note': '首次创建手环词条',
                'cited_refs': [1],
            }
        else:
            payload = {
                'title': '手环',
                'page_type': 'entity',
                'summary': '硬件成本85元，量产前需先打样再签约。',
                'content_md': '## 核心定位\n自研手环产品 [1]。\n## 沉淀经验\n先打样测试再签约 [1]。',
                'key_facts': ['硬件成本85元', '起订量500台'],
                'methodology_points': ['量产前必须先打样测试再签采购协议'],
                'change_note': '补充打样验证流程',
                'cited_refs': [1],
            }
        return SimpleNamespace(content=json.dumps(payload, ensure_ascii=False))

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    first = wiki_compiler.compile_topic_page(uid, '手环', node_id='node-band', firestore_client=db)
    assert first['version'] == 1
    assert first['citations'] == [{'conversation_id': 'conv-1', 'segment_ids': ['seg-1']}]

    # Second recording arrives in graph
    graph_state['nodes'][0]['conversation_sources'] = [{'conversation_id': 'conv-2', 'segment_ids': ['seg-2']}]
    second = wiki_compiler.compile_topic_page(uid, '手环', node_id='node-band', firestore_client=db)
    assert second['version'] == 2
    assert 'Existing Wiki page' in prompts[1]
    assert second['citations'] == [
        {'conversation_id': 'conv-1', 'segment_ids': ['seg-1']},
        {'conversation_id': 'conv-2', 'segment_ids': ['seg-2']},
    ]
    assert second['source_count'] == 2


def test_compile_topic_page_raises_when_no_evidence(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    with pytest.raises(ValueError, match='no_wiki_evidence'):
        wiki_compiler.compile_topic_page('uid-1', '不存在的主题', require_compute=False, firestore_client=db)


def test_suggest_and_distill_wiki(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    uid = 'uid-1'
    _seed_conversation(db, uid, 'conv-1', '硬件采购与量产沟通', [('seg-1', '移动SDK和技术对接需要谈好起订量和成本。')])
    _seed_conversation(db, uid, 'conv-2', '供应商备货计划', [('seg-2', '从供应商那边拿货五百台，硬件成本八十五。')])

    monkeypatch.setattr(
        wiki_compiler.cg,
        'get_mobile_graph',
        lambda _uid: {
            'nodes': [
                {
                    'id': 'n-hw',
                    'label': 'AI录音手环',
                    'node_type': 'thing',
                    'conversation_sources': [
                        {'conversation_id': 'conv-1', 'segment_ids': ['seg-1']},
                        {'conversation_id': 'conv-2', 'segment_ids': ['seg-2']},
                    ],
                },
                {
                    'id': 'n-noise',
                    'label': '我',
                    'node_type': 'person',
                    'conversation_sources': [{'conversation_id': 'conv-1', 'segment_ids': ['seg-1']}],
                },
            ],
            'edges': [],
        },
    )
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)
    monkeypatch.setattr(wiki_compiler.redis_db, 'try_acquire_wiki_distill_lock', lambda *_a, **_kw: True)
    monkeypatch.setattr(wiki_compiler.redis_db, 'release_wiki_distill_lock', lambda *_a, **_kw: None)

    suggestions = wiki_compiler.suggest_wiki_topics(uid, firestore_client=db)
    assert [s['title'] for s in suggestions] == ['AI录音手环']

    calls = {'n': 0}

    def fake_invoke(_prompt: str):
        calls['n'] += 1
        if calls['n'] == 1:
            return SimpleNamespace(content=json.dumps({'selected_titles': ['AI录音手环']}, ensure_ascii=False))
        if calls['n'] == 2:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'title': 'AI录音手环',
                        'page_type': 'entity',
                        'summary': '自研穿戴设备采购与成本概览。',
                        'content_md': '## 核心定位\n数据驱动 [1]',
                        'key_facts': ['起订量500台 [1]'],
                        'methodology_points': [],
                        'change_note': '自动蒸馏',
                        'cited_refs': [1, 2],
                    },
                    ensure_ascii=False,
                )
            )
        if calls['n'] == 3:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'methodologies': [
                            {'title': '硬件采购与成本控制方法论', 'conversation_ids': ['conv-1', 'conv-2', 'bogus-id']}
                        ]
                    },
                    ensure_ascii=False,
                )
            )
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '硬件采购与成本控制方法论',
                    'page_type': 'methodology',
                    'summary': '硬件采购与成本谈判的复用流程。',
                    'content_md': '## 核心原则与判断标准\n数据驱动 [1]',
                    'key_facts': ['起订量500台 [1]'],
                    'methodology_points': ['先谈起订量再对接SDK'],
                    'change_note': '自动蒸馏',
                    'cited_refs': [1, 2],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    report = wiki_compiler.distill_wiki(uid, max_entity_pages=1, max_methodologies=1, firestore_client=db)
    assert report['compiled_count'] == 2
    assert report['already_up_to_date'] is False
    assert report['errors'] == []
    types = [p['page_type'] for p in report['pages']]
    assert types == ['entity', 'methodology']
    calls_after_first = calls['n']

    # Second click with NO new recordings: 0 extra LLM calls, 0 new pages, 0 version bumps.
    second_report = wiki_compiler.distill_wiki(uid, max_entity_pages=1, max_methodologies=1, firestore_client=db)
    assert second_report['compiled_count'] == 0
    assert second_report['already_up_to_date'] is True
    assert calls['n'] == calls_after_first
    all_pages = wiki_db.list_pages(uid, firestore_client=db)
    assert len(all_pages) == 2
    assert all_pages[0]['page_type'] == 'methodology'
    assert {p['version'] for p in all_pages} == {1}


def test_compile_skips_unchanged_evidence_unless_forced_and_lock_blocks_reentry(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-lock'
    _seed_conversation(db, uid, 'conv-1', '手环沟通', [('seg-1', '手环内测价格四百九十九元。')])

    monkeypatch.setattr(
        wiki_compiler.cg,
        'get_mobile_graph',
        lambda _uid: {
            'nodes': [
                {
                    'id': 'node-band',
                    'label': '手环',
                    'node_type': 'thing',
                    'conversation_sources': [{'conversation_id': 'conv-1', 'segment_ids': ['seg-1']}],
                }
            ],
            'edges': [],
        },
    )
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)
    monkeypatch.setattr(wiki_compiler.redis_db, 'try_acquire_wiki_distill_lock', lambda *_a, **_kw: True)
    monkeypatch.setattr(wiki_compiler.redis_db, 'release_wiki_distill_lock', lambda *_a, **_kw: None)

    llm_calls = {'count': 0}

    def fake_invoke(_prompt: str):
        llm_calls['count'] += 1
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '手环',
                    'page_type': 'entity',
                    'summary': '内测价499元。',
                    'content_md': '## 核心定位\n内测价499元 [1]。',
                    'key_facts': ['内测价499元 [1]'],
                    'methodology_points': [],
                    'change_note': '沉淀价格',
                    'cited_refs': [1],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    p1 = wiki_compiler.compile_topic_page(uid, '手环', firestore_client=db)
    assert p1['version'] == 1
    assert p1['skipped_unchanged'] is False
    assert llm_calls['count'] == 1

    # Repeated open/compile with unchanged evidence skips LLM and preserves v1.
    p2 = wiki_compiler.compile_topic_page(uid, '手环', firestore_client=db)
    assert p2['version'] == 1
    assert p2['skipped_unchanged'] is True
    assert llm_calls['count'] == 1

    # Explicit force=True recompiles and bumps version to v2.
    p3 = wiki_compiler.compile_topic_page(uid, '手环', force=True, firestore_client=db)
    assert p3['version'] == 2
    assert p3['skipped_unchanged'] is False
    assert llm_calls['count'] == 2

    # Near-duplicate methodology proposal with no new recordings is deduped away;
    # with a new recording it reuses the existing title for in-place update.
    existing_meth = [{'title': '硬件采购与量产推进方法论', 'citations': [{'conversation_id': 'conv-1'}]}]
    assert (
        wiki_compiler._dedupe_methodology_proposals(
            [{'title': '硬件采购及量产推进指南', 'conversation_ids': ['conv-1']}],
            existing_meth,
        )
        == []
    )
    expanded = wiki_compiler._dedupe_methodology_proposals(
        [{'title': '硬件采购及量产推进指南', 'conversation_ids': ['conv-1', 'conv-2']}],
        existing_meth,
    )
    assert expanded == [{'title': '硬件采购与量产推进方法论', 'conversation_ids': ['conv-1', 'conv-2']}]

    # Per-user in-flight lock blocks concurrent re-entry.
    with wiki_compiler._user_distill_lock(uid):
        with pytest.raises(wiki_compiler.WikiDistillInProgressError):
            wiki_compiler.distill_wiki(uid, firestore_client=db)


def test_compile_topic_merges_near_duplicate_titles_and_sanitizes_stutter(monkeypatch: pytest.MonkeyPatch) -> None:
    from utils.llm.notes_output import sanitize_asr_stutter

    title_a = '股东退出、账务核查与公司注销决策清单'
    title_b = '公司股东退出、账务核查与注销决策清单'
    assert wiki_compiler._titles_similar(title_a, title_b)

    stutter = '哦，你是张总吗？对，你，你，你，你，你，你，你，你'
    cleaned = sanitize_asr_stutter(stutter)
    assert cleaned.count('你') <= 3
    assert cleaned.startswith('哦，你是张总吗？')

    db = _FakeFirestore()
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    uid = 'user-dedup'
    existing_id = wiki_db.wiki_page_id(title_a)
    wiki_db.save_page(
        uid,
        existing_id,
        {
            'title': title_a,
            'page_type': 'methodology',
            'summary': '现有股东退出核查流程。',
            'content_md': '## 核查流程\n先核查资金往来 [1]',
            'key_facts': [],
            'methodology_points': ['先核查资金往来。[1]'],
            'change_note': '初始建立',
            'citations': [{'conversation_id': 'c1', 'segment_ids': ['s1'], 'text': '核查', 'title': 't1'}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)
    monkeypatch.setattr(
        wiki_compiler,
        '_gather_evidence',
        lambda *_a, **_kw: (
            [{'conversation_id': 'c2', 'segment_id': 's2', 'title': 't2', 'recorded_at': '2026-12-13', 'text': '注销'}],
            [],
            [],
            'concept',
        ),
    )
    monkeypatch.setattr(
        wiki_compiler,
        '_compile_with_llm',
        lambda *_a, **_kw: {
            'title': title_a,
            'page_type': 'methodology',
            'summary': '合并后的股东退出与注销清单。[1]',
            'content_md': '## 核心流程\n先核查资金再注销 [1]',
            'key_facts': [],
            'methodology_points': ['先清账再注销。[1]'],
            'change_note': '合并相似词条',
            'cited_refs': {1},
        },
    )

    merged = wiki_compiler.compile_topic_page(
        uid,
        title_b,
        page_type='methodology',
        firestore_client=db,
    )
    assert merged['title'] == title_a
    assert merged['version'] == 2
    pages = wiki_db.list_pages(uid, firestore_client=db)
    assert len(pages) == 1


def test_list_pages_prioritizes_methodology_ahead_of_newer_entities(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    uid = 'uid-sort'

    wiki_db.save_page(
        uid,
        wiki_db.wiki_page_id('采购方法论'),
        {
            'title': '采购方法论',
            'page_type': 'methodology',
            'summary': '方法论摘要',
            'content_md': '## 适用场景与触发条件\n打样',
            'key_facts': [],
            'methodology_points': ['先打样再签约'],
            'change_note': '初始',
            'citations': [{'conversation_id': 'c1', 'segment_ids': ['s1']}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )
    wiki_db.save_page(
        uid,
        wiki_db.wiki_page_id('AI 录音手环'),
        {
            'title': 'AI 录音手环',
            'page_type': 'entity',
            'summary': '设备摘要',
            'content_md': '## 核心定位\n穿戴设备',
            'key_facts': ['成本85元'],
            'methodology_points': [],
            'change_note': '初始',
            'citations': [{'conversation_id': 'c2', 'segment_ids': ['s2']}],
        },
        page_type='entity',
        linked_node_ids=[],
        source_count=3,
        firestore_client=db,
    )
    # Force entity to have a newer updated_at than methodology.
    db.rows[('users', uid, 'wiki_pages', wiki_db.wiki_page_id('采购方法论'))]['updated_at'] = '2026-12-10T10:00:00+00:00'
    db.rows[('users', uid, 'wiki_pages', wiki_db.wiki_page_id('AI 录音手环'))]['updated_at'] = '2026-12-11T10:00:00+00:00'

    pages = wiki_db.list_pages(uid, firestore_client=db)
    assert [p['title'] for p in pages] == ['采购方法论', 'AI 录音手环']


def test_select_worthy_entity_topics_filters_generic_handles_empty_and_fails_open(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    candidates = [
        {'page_id': 'p1', 'node_id': 'n1', 'title': '硬件', 'page_type': 'entity', 'recording_count': 6, 'degree': 8},
        {'page_id': 'p2', 'node_id': 'n2', 'title': '用户', 'page_type': 'person', 'recording_count': 5, 'degree': 7},
        {
            'page_id': 'p3',
            'node_id': 'n3',
            'title': 'AI 录音手环',
            'page_type': 'entity',
            'recording_count': 3,
            'degree': 4,
        },
    ]

    captured_prompts: list[str] = []
    responses = iter(
        [
            SimpleNamespace(content=json.dumps({'selected_titles': ['AI 录音手环']}, ensure_ascii=False)),
            SimpleNamespace(content=json.dumps({'selected_titles': []}, ensure_ascii=False)),
            SimpleNamespace(content='not json at all'),
        ]
    )

    def fake_invoke(prompt: str):
        captured_prompts.append(prompt)
        return next(responses)

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    selected = wiki_compiler._select_worthy_entity_topics(
        'uid-1',
        candidates,
        max_items=2,
        edge_context={'n3': ['包含 语音转写']},
    )
    assert [item['title'] for item in selected] == ['AI 录音手环']
    assert '包含 语音转写' in captured_prompts[0]
    assert 'REJECT bare generic category nouns' in captured_prompts[0]

    assert wiki_compiler._select_worthy_entity_topics('uid-1', candidates, max_items=2) == []
    fallback = wiki_compiler._select_worthy_entity_topics('uid-1', candidates, max_items=2)
    assert [item['title'] for item in fallback] == ['硬件', '用户']


def test_compile_with_llm_prompt_enforces_clean_summary_and_no_meta_commentary(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    captured: list[str] = []

    def fake_invoke(prompt: str):
        captured.append(prompt)
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': 'AI 录音手环',
                    'page_type': 'entity',
                    'summary': '面向会议与日常记录的穿戴录音设备。',
                    'content_md': '## 核心定位\n穿戴录音设备 [1]。',
                    'key_facts': ['单机成本85元 [1]'],
                    'methodology_points': [],
                    'change_note': '首次建立词条',
                    'cited_refs': [1],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    wiki_compiler._compile_with_llm(
        'uid-1',
        title='AI 录音手环',
        page_type='entity',
        existing_page=None,
        evidence_blocks=[
            {
                'ref': 1,
                'recorded_date': '2026-12-10',
                'conversation_title': '量产会议',
                'text': 'AI 录音手环单机成本85元。',
            }
        ],
        related_edges=[],
    )
    prompt = captured[0]
    assert '现有材料中' in prompt
    assert '证据边界' in prompt
    assert 'Non-duplication & field division' in prompt
    assert 'WITHOUT [ref] citation brackets' in prompt
    assert 'page_type!="methodology"' in prompt
    assert 'concrete, verifiable hard facts' in prompt
    assert 'Recording overviews' not in prompt  # none provided in evidence_blocks
    assert '讨论中提出' in prompt
    assert 'disambiguate them naturally' in prompt.lower()
    assert '德物' not in prompt
    assert '收电费' not in prompt
    assert '备选方案' in prompt

    wiki_compiler._compile_with_llm(
        'uid-1',
        title='硬件订阅定价方法',
        page_type='methodology',
        existing_page=None,
        evidence_blocks=[
            {
                'ref': 1,
                'recorded_date': '2026-12-10',
                'conversation_title': '定价会议',
                'text': '备选方案一月订阅9.9元，方案二押金360元满年退。',
            }
        ],
        related_edges=[],
    )
    assert 'Markdown comparison tables' in captured[1]


def test_methodology_full_recording_chunking_and_overview_context(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    uid = 'uid-full'
    segments = [
        (
            f'seg-{i}',
            f'第{i}段开场闲聊和过渡内容，主要确认参会时间、会议室设备、环境声音测试以及各部门最近两周的日常工作排期安排。',
        )
        for i in range(12)
    ]
    segments.extend(
        [
            (
                'seg-12',
                '硬件当前成本约350元，计划自产压到100元出头，这是核心定价锚点，也是后续决定是否做渠道分销的关键前提条件。',
            ),
            (
                'seg-13',
                '消费者对299元和499元有门槛，但订阅费每月9块9到10元更容易接受，避免一次性买断199终身会员后用户吃灰流失。',
            ),
            (
                'seg-14',
                '备选方案一：买服务送硬件，前3到6个月免费使用，半年后按月收取订阅费，借鉴宽带和手机卡经销商持续分润的复利逻辑。',
            ),
            (
                'seg-15',
                '备选方案二：收360元硬件押金，软件按一天1块钱收费，用满365天全额退押金，既降低单店试错门槛又锁住持续使用的数据流。',
            ),
            (
                'seg-16',
                '得物渠道抽成15%到20%佣金，平台自带流量但要求入仓或自打包，和抖音达人带货先定账号定位再分发的链路完全不同。',
            ),
        ]
    )
    segments.extend(
        [
            (
                f'seg-{i}',
                f'第{i}段补充讨论：通过去义乌找更好看的表带替换降低重新开模成本，用不同包装和话术分别面向C端创作者和B端线下门店销售。',
            )
            for i in range(17, 25)
        ]
    )
    _seed_conversation(db, uid, 'conv-long', '设备订阅模式与定价讨论', segments)
    db.rows[('users', uid, 'conversations', 'conv-long')]['structured']['overview'] = (
        '讨论硬件成本350降至100元、押金满年退、买服务送硬件以及得物渠道佣金。'
    )

    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)

    captured_prompts: list[str] = []

    def fake_invoke(prompt: str):
        captured_prompts.append(prompt)
        import re

        deposit_match = re.search(r'"ref":\s*(\d+),\s*"text":\s*"[^"]*收360元硬件押金', prompt)
        cost_match = re.search(r'"ref":\s*(\d+),\s*"text":\s*"[^"]*硬件当前成本约350元', prompt)
        r_cost = int(cost_match.group(1)) if cost_match else 2
        r_dep = int(deposit_match.group(1)) if deposit_match else 3
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '硬件订阅与渠道定价方法',
                    'page_type': 'methodology',
                    'summary': '通过降低前端硬件门槛与订阅绑定实现长期回收。',
                    'content_md': f'## 判断标准与操作步骤\n硬件押金360元，一天1元，满365天退押金 [{r_dep}]。',
                    'key_facts': [f'硬件当前成本350元，目标100元出头 [{r_cost}]'],
                    'methodology_points': ['当单店担心试错风险时 -> 采用押金+1元/天+满年退'],
                    'change_note': '基于完整录音生成',
                    'cited_refs': [r_cost, r_dep],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    page = wiki_compiler.compile_topic_page(
        uid,
        '硬件订阅与渠道定价方法',
        page_type='methodology',
        conversation_ids=['conv-long'],
        firestore_client=db,
    )
    prompt = captured_prompts[0]
    assert 'Recording overviews' in prompt
    assert prompt.index('Evidence excerpts:') < prompt.index('Recording overviews')
    assert '讨论硬件成本350降至100元' in prompt
    assert '收360元硬件押金' in prompt
    assert '得物渠道抽成15%到20%' in prompt
    assert '通过去义乌找更好看的表带替换降低重新开模成本' in prompt
    # Late chunk anchor segment IDs should be stored in citations, not just seg-0..3.
    cited_sids = set(page['citations'][0]['segment_ids'])
    assert not cited_sids.issubset({'seg-0', 'seg-1', 'seg-2', 'seg-3'})
    assert page['citation_refs']


def test_methodology_force_recompile_unlocks_stale_citations_and_preserves_unreopened(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-unlock'
    segs_a = [(f'a-{i}', f'录音A第{i}段常规开场铺垫，说明门店背景和人员分工情况。') for i in range(10)]
    segs_a.extend(
        [
            ('a-10', '录音A核心结论：押金360元，按天1元收费，满一年退押金。'),
            ('a-11', '录音A核心结论：线下门店集中收集话术，沉淀销冠经验。'),
            ('a-12', '录音A收尾：同一硬件换包装即可面向不同人群销售。'),
        ]
    )
    _seed_conversation(db, uid, 'conv-a', '门店沟通与收费', segs_a)
    _seed_conversation(db, uid, 'conv-b', '历史独立录音', [('b-0', '历史录音B已沉淀，不在本次重编列表中。')])

    segs_c = [(f'c-{i}', f'录音C第{i}段讨论海外独立站SEO与低成本服务器部署。') for i in range(10)]
    segs_c.append(('c-10', '录音C核心结论：目标把硬件成本压到100元出头，月订阅9.9元。'))
    _seed_conversation(db, uid, 'conv-c', '硬件成本与海外冷启动', segs_c)

    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)

    page_id = wiki_db.wiki_page_id('穿戴硬件商业化方法')
    wiki_db.save_page(
        uid,
        page_id,
        {
            'title': '穿戴硬件商业化方法',
            'page_type': 'methodology',
            'summary': '旧版摘要，口径未明确。',
            'content_md': '## 核心原则\n旧版内容 [1]。',
            'key_facts': [],
            'methodology_points': ['旧版泛泛建议'],
            'change_note': '初始',
            'citations': [
                {'conversation_id': 'conv-a', 'segment_ids': ['a-0']},
                {'conversation_id': 'conv-b', 'segment_ids': ['b-0']},
            ],
            'citation_refs': [
                {'ref': 1, 'conversation_id': 'conv-a', 'segment_id': 'a-0'},
                {'ref': 2, 'conversation_id': 'conv-b', 'segment_id': 'b-0'},
            ],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=2,
        firestore_client=db,
    )

    # Mark conv-b deleted/ineligible so it won't be reopened, verifying un-reopened provenance stays intact.
    db.rows[('users', uid, 'conversations', 'conv-b')]['discarded'] = True

    captured: list[str] = []

    def fake_invoke(prompt: str):
        captured.append(prompt)
        # Cite the very last ref assigned (guaranteed to be in the late chunk of conv-c / conv-a, not a-0).
        import re

        refs = [int(m) for m in re.findall(r'"ref":\s*(\d+)', prompt)]
        late_ref = max(refs)
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '穿戴硬件商业化方法',
                    'page_type': 'methodology',
                    'summary': '结合硬件控本、押金订阅与门店话术分析的新版方案。',
                    'content_md': f'## 判断标准与操作步骤\n采用押金满年退与低价月订阅 [{late_ref}]。',
                    'key_facts': [f'目标硬件成本100元出头 [{late_ref}]'],
                    'methodology_points': ['用押金+按天计费降低单店试错门槛'],
                    'change_note': '按完整录音重编',
                    'cited_refs': [late_ref],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    updated = wiki_compiler.compile_topic_page(
        uid,
        '穿戴硬件商业化方法',
        page_id=page_id,
        conversation_ids=['conv-c'],
        force=True,
        firestore_client=db,
    )
    prompt = captured[0]
    assert 'FRESH structural re-synthesis' in prompt
    assert '押金360元' in prompt
    assert '硬件成本压到100元出头' in prompt
    assert updated['version'] == 2
    by_cid = {item['conversation_id']: item['segment_ids'] for item in updated['citations']}
    # Un-reopened conv-b keeps its historical citation.
    assert by_cid.get('conv-b') == ['b-0']
    # Reopened conv-a/conv-c are no longer locked to stale a-0.
    assert by_cid.get('conv-a') != ['a-0']
    assert 'a-0' not in {r['segment_id'] for r in updated['citation_refs']}


def test_non_methodology_removed_citation_is_not_replaced(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    uid = 'uid-entity-guard'
    _seed_conversation(
        db,
        uid,
        'conv-1',
        '硬件沟通',
        [('seg-keep', '这段保留但不是之前引用的片段。')],
    )
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})

    blocks, _, _, _ = wiki_compiler._gather_evidence(
        uid,
        'AI录音手环',
        previous_sources=[{'conversation_id': 'conv-1', 'segment_ids': ['seg-removed']}],
        page_type='entity',
        firestore_client=db,
    )
    assert blocks == []


def test_force_recompile_drops_stale_draft_when_all_sources_reopened(monkeypatch: pytest.MonkeyPatch) -> None:
    db = _FakeFirestore()
    uid = 'uid-no-anchor'
    _seed_conversation(db, uid, 'conv-1', '订阅定价讨论', [('s1', '硬件成本350元，目标压至100元出头，月订阅9.9元。')])
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)

    page_id = wiki_db.wiki_page_id('硬件订阅定价方法')
    wiki_db.save_page(
        uid,
        page_id,
        {
            'title': '硬件订阅定价方法',
            'page_type': 'methodology',
            'summary': '口径未明确，不可推出毛利率。',
            'content_md': '## 核心原则\n旧审计腔内容 [1]。',
            'key_facts': [],
            'methodology_points': ['旧建议'],
            'change_note': '初始',
            'citations': [{'conversation_id': 'conv-1', 'segment_ids': ['s1']}],
            'citation_refs': [{'ref': 1, 'conversation_id': 'conv-1', 'segment_id': 's1'}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )
    captured: list[str] = []

    def fake_invoke(prompt: str):
        captured.append(prompt)
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '硬件订阅定价方法',
                    'page_type': 'methodology',
                    'summary': '以100元级硬件获客，靠9.9元/月订阅留存。',
                    'content_md': '## 判断标准与操作步骤\n硬件成本350→100元 [1]。',
                    'key_facts': ['硬件成本：现350元，目标100元出头 [1]'],
                    'methodology_points': ['当硬件成本过高时 -> 先压成本至100元级'],
                    'change_note': '全新重编',
                    'cited_refs': [1],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    # Even with force=False, legacy heading '## 核心原则' triggers auto_refresh structural re-synthesis!
    updated = wiki_compiler.compile_topic_page(uid, '硬件订阅定价方法', page_id=page_id, firestore_client=db)
    assert updated['version'] == 2
    assert 'Previous Wiki draft' not in captured[0]
    assert 'Existing Wiki page' not in captured[0]
    assert '旧审计腔内容' not in captured[0]


def test_density_pruning_keeps_numeric_chunks_over_chatter() -> None:
    segs = [
        ('s0', '嗯嗯对对好的是的嗯嗯对对好的是的嗯嗯对对好的是的嗯嗯对对好的是的' * 25),
        ('s1', '今天硬件成本350元，自产目标压到100元出头；如果月销只有100台，毛利100%也赚不到钱，必须结合9.9元/月订阅。'),
        ('s2', '啊啊哦哦哈哈对对对是的是的啊啊哦哦哈哈对对对是的是的啊啊哦哦哈哈对对对是的是的' * 25),
        ('s3', '得物渠道抽成15%到20%佣金，避免盲目开模，先用义乌表带换壳区分男女款，降低冷启动风险。'),
    ]
    kept = wiki_compiler._chunk_recording_segments(
        'cid-1',
        [{'id': sid, 'text': txt} for sid, txt in segs],
        max_blocks=2,
        max_chars=1_200,
        topic_hint='硬件成本 定价 渠道',
    )
    kept_ids = [sid for sid, _ in kept]
    assert kept_ids == ['s1', 's3']


def test_discover_methodologies_orders_newest_first_skips_noise_and_allows_orthogonal_topics(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-discover'
    # Noise recording (too short)
    db.rows[('users', uid, 'conversations', 'c-noise')] = {
        'id': 'c-noise',
        'status': 'completed',
        'created_at': '2026-12-24T12:00:00+00:00',
        'structured': {'title': '嗯。', 'overview': ''},
        'transcript_segments': [{'id': 'n0', 'text': '嗯。'}],
    }
    # Older covered long multi-topic recording
    long_segs = [{'id': f'l{i}', 'text': f'第{i}段讨论AI设计信任边界、北美市场与出海冷启动预算分配方案，包含1000条KOC和30万订阅数据。'} for i in range(60)]
    db.rows[('users', uid, 'conversations', 'c-old-long')] = {
        'id': 'c-old-long',
        'status': 'completed',
        'created_at': '2026-12-18T10:00:00+00:00',
        'structured': {'title': 'AI设计信任边界与出海圆桌', 'overview': '前面讨论有边界的AI设计，中后段讨论出海增长圆桌。'},
        'transcript_segments': long_segs,
    }
    # Newer uncovered overview-less recording
    db.rows[('users', uid, 'conversations', 'c-new-no-ov')] = {
        'id': 'c-new-no-ov',
        'status': 'completed',
        'created_at': '2026-12-24T09:00:00+00:00',
        'structured': {'title': '抖音批量素材投流讨论', 'overview': ''},
        'transcript_segments': [
            {'id': 'd0', 'text': '首日打满200条素材加30个标题，单品先冲1000单降流量成本，商家自充投流系统结算5%佣金。'},
            {'id': 'd1', 'text': '爆款前3秒拼接实拍画面做防判重裂变，避开无资质充电宝和U盘类目。'},
        ],
    }

    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())

    wiki_db.save_page(
        uid,
        wiki_db.wiki_page_id('AI产品信任边界设计'),
        {
            'title': 'AI产品信任边界设计',
            'page_type': 'methodology',
            'summary': '可控透明的人机协作边界。',
            'content_md': '## 判断标准与操作步骤\n过程可见 [1]。',
            'key_facts': [],
            'methodology_points': ['过程可见'],
            'change_note': '初始',
            'citations': [{'conversation_id': 'c-old-long', 'segment_ids': ['l0']}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )

    captured: list[str] = []

    def fake_invoke(prompt: str):
        captured.append(prompt)
        return SimpleNamespace(
            content=json.dumps(
                {
                    'methodologies': [
                        {'title': 'AI产品信任边界设计方案', 'conversation_ids': ['c-old-long']},
                        {'title': 'AI产品出海增长冷启动方法', 'conversation_ids': ['c-old-long']},
                        {'title': '抖音批量素材投流SOP', 'conversation_ids': ['c-new-no-ov']},
                    ]
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    proposals, digest = wiki_compiler._discover_methodologies(uid, firestore_client=db)
    assert digest
    prompt = captured[0]
    assert 'c-noise' not in prompt
    assert 'timeline_highlights' in prompt
    assert '可控透明的人机协作边界' in prompt
    recordings_part = prompt.split('Recordings:\n', 1)[1]
    assert recordings_part.index('c-new-no-ov') < recordings_part.index('c-old-long')
    titles = [p['title'] for p in proposals]
    assert 'AI产品信任边界设计方案' not in titles  # deduped against existing
    assert 'AI产品出海增长冷启动方法' in titles  # orthogonal topic allowed on covered long recording
    assert '抖音批量素材投流SOP' in titles


def test_custom_topic_uses_semantic_recording_recall_and_raises_when_empty(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-custom'
    _seed_conversation(
        db,
        uid,
        'conv-overseas',
        'AI产品全球化交流',
        [
            ('s0', 'Hyper3D在45天内实现0到500万美元营收，提前3个月规划CES并联系北美达人。'),
            ('s1', '国内爆款视频付费拿授权后，在海外1到2周密集投放测试反馈。'),
        ],
    )
    _seed_conversation(
        db,
        uid,
        'conv-lunch',
        '午餐闲聊',
        [('l0', '今天中午去楼下吃牛肉面还是盖浇饭，顺便买杯咖啡。')],
    )
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)

    calls: list[str] = []

    def fake_invoke(prompt: str):
        calls.append(prompt)
        if 'Select up to 6 recordings' in prompt:
            if '火星移民' in prompt:
                return SimpleNamespace(content=json.dumps({'conversation_ids': []}))
            return SimpleNamespace(content=json.dumps({'conversation_ids': ['conv-overseas', 'invalid-id']}))
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '出海冷启动',
                    'page_type': 'methodology',
                    'summary': '用授权复刻与1至2周脉冲投放快速验证海外需求。',
                    'content_md': '## 判断标准与操作步骤\n提前3个月规划CES [1]。',
                    'key_facts': ['Hyper3D：45天0到500万美元营收 [1]'],
                    'methodology_points': ['当国内已有爆款素材时 -> 先买授权再1至2周脉冲测试'],
                    'change_note': '自定义主题生成',
                    'cited_refs': [1],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    page = wiki_compiler.compile_topic_page(
        uid,
        '出海冷启动',
        page_type='methodology',
        firestore_client=db,
    )
    assert page['title'] == '出海冷启动'
    assert [c['conversation_id'] for c in page['citations']] == ['conv-overseas']
    assert any('Select up to 6 recordings' in p for p in calls)

    with pytest.raises(ValueError, match='no_wiki_evidence'):
        wiki_compiler.compile_topic_page(uid, '火星移民', page_type='entity', firestore_client=db)

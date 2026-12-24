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
                    'label': '硬件',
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
    assert [s['title'] for s in suggestions] == ['硬件']

    calls = {'n': 0}

    def fake_invoke(_prompt: str):
        calls['n'] += 1
        if calls['n'] == 1:
            return SimpleNamespace(content=json.dumps({'selected_titles': ['硬件']}, ensure_ascii=False))
        if calls['n'] == 2:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'title': '硬件',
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

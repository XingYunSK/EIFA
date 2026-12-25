"""Golden Dec 18 regression suite for LLM Wiki compiler optimizations."""

from __future__ import annotations

import json
import re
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
        self._ops: list[tuple[tuple[str, ...], dict[str, Any]]] = []
        self._read_only = False
        self._max_attempts = 1
        self._id: bytes | None = None

    def _clean_up(self) -> None:
        self._id = None

    def _begin(self, retry_id: bytes | None = None) -> None:
        self._id = retry_id or b'fake-wiki-tx'

    def set(self, ref: _FakeDocRef, data: dict[str, Any]) -> None:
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


def _seed_dec18_long_recording(db: _FakeFirestore, uid: str, cid: str = 'e6bb6909') -> None:
    segments = []
    # Build ~23,000+ chars spanning early (trust), mid (Hyper3D / KOL / Cloud Hunt), and late (CES / robotics).
    for i in range(60):
        if i == 5:
            text = 'EARLY_TRUST_BOUNDARY: 半导体材料光刻胶研发团队用模块化 Agent 10个月完成两轮千万级融资，获iF设计奖，过程可追溯可随时打断。' + ('细节补充' * 190)
        elif i == 25:
            text = 'MID_HYPER3D_CASE: Hyper3D 在45天内用极低预算从0做到500万美元营收，Cloud Hunt 累计9.5万个Agent和5万次成功竞标。' + ('细节补充' * 190)
        elif i == 38:
            text = 'MID_KOL_SOP: 啊哈CREATOR解决100封冷邮件仅5回复1到2成交痛点，AI全链路把1到2个月交付压至3到5天，ACE Building月发1000条KOC。' + ('细节补充' * 190)
        elif i == 55:
            text = 'LATE_CES_ROBOTICS: CES至少提前3个月规划，中国展商占一半；具身智能3年静默期，优先选2家头部法资车企共创，做好二维码留资回访。' + ('细节补充' * 190)
        else:
            text = f'ROUNDTABLE_SEG_{i:02d}: 现场过渡与嘉宾串场交流，确认麦克风音量、翻页笔和下一位发言顺序。' + ('嗯对好的' * 190)
        segments.append(
            {'id': f'seg-{i:02d}', 'speaker_id': i % 3, 'text': text, 'start': float(i * 90), 'end': float(i * 90 + 80)}
        )

    overview = (
        '## 出海判断与 AI 信任边界\n薇儿分享1到100出海与光刻胶案例。\n'
        + ('## 中段业务拆解\n介绍啊哈CREATOR与Cloud Hunt双边市场机制、Hyper3D 45天500万美元营收。\n' * 40)
        + '## 尾部CES与机器人\n中国展商占一半，提前3个月规划，二维码留资闭环，法国车企标杆共创。'
    )
    assert len(overview) > 2_000
    assert sum(len(s['text']) for s in segments) > 20_000
    db.rows[('users', uid, 'conversations', cid)] = {
        'id': cid,
        'status': 'completed',
        'created_at': '2026-12-18T11:05:44+00:00',
        'structured': {'title': 'AI 出海、增长与 CES 圆桌交流', 'overview': overview},
        'transcript_segments': segments,
    }


def _patch_common(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(wiki_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    monkeypatch.setattr(wiki_compiler, 'track_usage', lambda *_a, **_kw: nullcontext())
    monkeypatch.setattr(wiki_compiler, 'require_generated_compute', lambda *_a, **_kw: None)
    monkeypatch.setattr(wiki_compiler.redis_db, 'try_acquire_wiki_distill_lock', lambda *_a, **_kw: True)
    monkeypatch.setattr(wiki_compiler.redis_db, 'release_wiki_distill_lock', lambda *_a, **_kw: None)
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})


def test_discover_retains_full_overview_and_chronological_timeline_highlights(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-dec18'
    _seed_dec18_long_recording(db, uid)
    _patch_common(monkeypatch)

    captured: list[str] = []

    def fake_invoke(prompt: str):
        captured.append(prompt)
        return SimpleNamespace(content=json.dumps({'methodologies': []}, ensure_ascii=False))

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    proposals, digest = wiki_compiler._discover_methodologies(uid, firestore_client=db)
    assert proposals == []
    assert digest
    prompt = captured[0]
    recordings_json = prompt.split('Recordings:\n', 1)[1]
    recordings = json.loads(recordings_json)
    assert len(recordings) == 1
    entry = recordings[0]
    # Full 2,000+ char overview is kept instead of truncated at 1,200 chars.
    assert len(entry['overview']) > 2_000
    assert '尾部CES与机器人' in entry['overview']
    # Chronological timeline highlights cover multiple buckets (> 2,000 chars total, not 1 block / 280 chars).
    blocks = entry['timeline_highlights'].split(' | ')
    assert len(blocks) >= 6
    assert len(entry['timeline_highlights']) > 2_000
    assert any('EARLY_TRUST_BOUNDARY' in b for b in blocks)
    assert any('MID_HYPER3D_CASE' in b or 'MID_KOL_SOP' in b for b in blocks)
    assert any('LATE_CES_ROBOTICS' in b for b in blocks)


def test_chunked_compilation_uses_exact_segment_level_citation_refs(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-seg-refs'
    segs = [
        {'id': f'seg-{i}', 'speaker_id': 0, 'text': f'第{i}段常规铺垫内容，长度足够凑成多个同块片段。' * 4, 'start': float(i * 10), 'end': float(i * 10 + 9)}
        for i in range(44)
    ]
    segs.append({'id': 'seg-45', 'speaker_id': 0, 'text': 'Cloud Hunt 演讲收尾：免费先用拿到结果再付钱，欢迎来许愿。', 'start': 450.0, 'end': 460.0})
    for i in range(46, 50):
        segs.append({'id': f'seg-{i}', 'speaker_id': 0, 'text': f'过渡段落{i}介绍现场嘉宾背景。', 'start': float(i * 10), 'end': float(i * 10 + 9)})
    segs.append({'id': 'seg-50', 'speaker_id': 1, 'text': 'Hyper3D_EXACT_TARGET: 45天内极低预算实现0到500万美元营收。', 'start': 500.0, 'end': 515.0})

    db.rows[('users', uid, 'conversations', 'conv-exact')] = {
        'id': 'conv-exact',
        'status': 'completed',
        'created_at': '2026-12-18T11:05:44+00:00',
        'structured': {'title': '圆桌案例', 'overview': 'Hyper3D 与 Cloud Hunt'},
        'transcript_segments': segs,
    }
    _patch_common(monkeypatch)

    def fake_invoke(prompt: str):
        # Extract the exact ref attached to Hyper3D_EXACT_TARGET inside evidence JSON.
        m = re.search(r'"ref":\s*(\d+),\s*"text":\s*"[^"]*Hyper3D_EXACT_TARGET', prompt)
        assert m, 'Expected Hyper3D_EXACT_TARGET to carry its own segment-level ref'
        target_ref = int(m.group(1))
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': 'Hyper3D 增长案例',
                    'page_type': 'entity',
                    'summary': 'Hyper3D 实现高速冷启动增长。',
                    'content_md': f'## 核心定位\n45天0到500万美元 [{target_ref}]。',
                    'key_facts': [f'Hyper3D：45天0到500万美元 [{target_ref}]'],
                    'methodology_points': [],
                    'change_note': '精确段级引用测试',
                    'cited_refs': [target_ref],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    page = wiki_compiler.compile_topic_page(
        uid,
        'Hyper3D 增长案例',
        page_type='entity',
        conversation_ids=['conv-exact'],
        firestore_client=db,
    )
    assert len(page['citation_refs']) == 1
    assert page['citation_refs'][0]['segment_id'] == 'seg-50'
    assert page['citations'][0]['segment_ids'] == ['seg-50']
    assert page['compiler_version'] == wiki_compiler.COMPILER_PROMPT_VERSION


def test_distill_auto_refreshes_stale_legacy_methodology_and_is_idempotent(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-stale'
    _seed_dec18_long_recording(db, uid, cid='e6bb6909')
    _patch_common(monkeypatch)

    page_id = wiki_db.wiki_page_id('AI产品信任边界与人机协作设计方法')
    wiki_db.save_page(
        uid,
        page_id,
        {
            'title': 'AI产品信任边界与人机协作设计方法',
            'page_type': 'methodology',
            'summary': '旧版摘要。',
            'content_md': '## 核心原则\n材料指出信任重要 [1]。\n## 适用边界与案例\n证据边界：未给出可泛化结论。',
            'key_facts': [],
            'methodology_points': ['先定义任务'],
            'change_note': '旧版',
            'compiler_version': 0,
            'citations': [{'conversation_id': 'e6bb6909', 'segment_ids': ['seg-00', 'seg-01']}],
            'citation_refs': [{'ref': 1, 'conversation_id': 'e6bb6909', 'segment_id': 'seg-00'}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )
    # Seed a stale scan digest that previously blocked discovery/refresh.
    wiki_db.save_distill_state(uid, {'last_methodology_scan_digest': 'old-digest'}, firestore_client=db)

    llm_calls = {'compile': 0, 'discover': 0}

    def fake_invoke(prompt: str):
        if 'propose 0 to 8' in prompt:
            llm_calls['discover'] += 1
            return SimpleNamespace(content=json.dumps({'methodologies': []}, ensure_ascii=False))
        llm_calls['compile'] += 1
        refs = [int(m) for m in re.findall(r'"ref":\s*(\d+)', prompt)]
        r1, r2, r3 = refs[0], refs[len(refs) // 2], refs[-1]
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': 'AI产品信任边界与人机协作设计方法',
                    'page_type': 'methodology',
                    'summary': '模块化、可追溯、可随时打断的协作流程才能建立美国市场 AI 信任。',
                    'content_md': (
                        f'## 判断标准与操作步骤\n按阶段拆解模块并保留溯源 [{r1}][{r2}]。\n'
                        f'## 踩坑与反例\n全自动黑盒方案被专业用户拒绝 [{r3}]。\n'
                        f'## 真实案例与适用场景\n光刻胶团队 10 个月两轮千万级融资 [{r1}]。'
                    ),
                    'key_facts': [f'光刻胶案例：10个月两轮千万级融资 [{r1}]'],
                    'methodology_points': ['当面向高精度场景 -> 拆分模块并展示过程与把握度'],
                    'change_note': '按新版编译器重编',
                    'cited_refs': [r1, r2, r3],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    first = wiki_compiler.distill_wiki(uid, max_entity_pages=0, max_methodologies=3, firestore_client=db)
    assert first['compiled_count'] == 1
    assert first['pages'][0]['id'] == page_id
    assert first['pages'][0]['version'] == 2
    assert first['pages'][0]['compiler_version'] == wiki_compiler.COMPILER_PROMPT_VERSION
    assert '## 核心原则' not in first['pages'][0]['content_md']
    assert '证据边界' not in first['pages'][0]['content_md']
    assert llm_calls['compile'] == 1
    assert llm_calls['discover'] == 1

    # Second run is completely idempotent: 0 refreshes, 0 discovery calls, 0 LLM calls.
    calls_before = dict(llm_calls)
    second = wiki_compiler.distill_wiki(uid, max_entity_pages=0, max_methodologies=3, firestore_client=db)
    assert second['compiled_count'] == 0
    assert second['already_up_to_date'] is True
    assert llm_calls == calls_before


def test_organization_maps_to_entity_and_generic_stopwords_filtered(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    assert wiki_compiler.normalize_wiki_page_type(None, fallback_node_type='organization') == 'entity'
    assert wiki_compiler.normalize_wiki_page_type(None, fallback_node_type='person') == 'person'
    assert wiki_compiler.normalize_wiki_page_type(None, fallback_node_type='event') == 'project'

    db = _FakeFirestore()
    uid = 'uid-stops'
    _patch_common(monkeypatch)
    monkeypatch.setattr(
        wiki_compiler.cg,
        'get_mobile_graph',
        lambda _uid: {
            'nodes': [
                {'id': 'g1', 'label': 'AI', 'node_type': 'concept', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1', 's2']}]},
                {'id': 'g2', 'label': '平台', 'node_type': 'organization', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1', 's2']}]},
                {'id': 'g3', 'label': '软件', 'node_type': 'thing', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'g4', 'label': '用户', 'node_type': 'person', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'g5', 'label': '硬件', 'node_type': 'thing', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'g6', 'label': '账号', 'node_type': 'concept', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'k1', 'label': '啊哈 CREATOR', 'node_type': 'organization', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'k2', 'label': 'Cloud Hunt', 'node_type': 'organization', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'k3', 'label': 'AI录音手环', 'node_type': 'thing', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
                {'id': 'k4', 'label': '漕河泾超级创业社区', 'node_type': 'organization', 'conversation_sources': [{'conversation_id': 'c1', 'segment_ids': ['s1']}]},
            ],
            'edges': [],
        },
    )
    suggestions = wiki_compiler.suggest_wiki_topics(uid, firestore_client=db)
    by_title = {item['title']: item['page_type'] for item in suggestions}
    for bad in ('AI', '平台', '软件', '用户', '硬件', '账号'):
        assert bad not in by_title
    assert by_title['啊哈 CREATOR'] == 'entity'
    assert by_title['Cloud Hunt'] == 'entity'
    assert by_title['AI录音手环'] == 'entity'
    assert by_title['漕河泾超级创业社区'] == 'entity'


def test_post_compile_quality_gate_retries_and_strips_summary_refs(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-gate'
    db.rows[('users', uid, 'conversations', 'c-gate')] = {
        'id': 'c-gate',
        'status': 'completed',
        'created_at': '2026-12-18T11:05:44+00:00',
        'structured': {'title': '测试', 'overview': '测试'},
        'transcript_segments': [{'id': f's{i}', 'speaker_id': 0, 'text': f'内容片段{i}包含具体规则与数字{i*10}元。'} for i in range(25)],
    }
    _patch_common(monkeypatch)
    prompts: list[str] = []

    def fake_invoke(prompt: str):
        prompts.append(prompt)
        if len(prompts) == 1:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'title': '质量门禁测试',
                        'page_type': 'methodology',
                        'summary': '含引用括号的摘要 [1]。',
                        'content_md': '## 核心原则\n证据边界：材料指出需进一步验证 [1]。',
                        'key_facts': [],
                        'methodology_points': ['先验证'],
                        'change_note': '首轮劣质输出',
                        'cited_refs': [1],
                    },
                    ensure_ascii=False,
                )
            )
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '质量门禁测试',
                    'page_type': 'methodology',
                    'summary': '干净的独立摘要 [2]。',
                    'content_md': '## 判断标准与操作步骤\n按步骤执行 [1][2][3]。',
                    'key_facts': ['测试参数：20元 [2]'],
                    'methodology_points': ['当X成立 -> 执行Y'],
                    'change_note': '重试修复',
                    'cited_refs': [1, 2, 3],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    page = wiki_compiler.compile_topic_page(
        uid,
        '质量门禁测试',
        page_type='methodology',
        conversation_ids=['c-gate'],
        firestore_client=db,
    )
    assert len(prompts) == 2
    assert 'Quality fixes required on retry:' in prompts[1]
    assert '##' in page['content_md']
    assert '## 核心原则' not in page['content_md']
    assert '证据边界' not in page['content_md']
    assert '[2]' not in page['summary']


def test_sync_conversation_to_wiki_decomposes_multi_topic_and_rejects_empty(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-sync'
    _seed_dec18_long_recording(db, uid, cid='e6bb6909')
    db.rows[('users', uid, 'conversations', 'c-empty')] = {
        'id': 'c-empty',
        'status': 'completed',
        'created_at': '2026-12-18T12:00:00+00:00',
        'structured': {'title': '短噪音', 'overview': ''},
        'transcript_segments': [{'id': 'e0', 'text': '嗯。'}],
    }
    _patch_common(monkeypatch)

    existing_id = wiki_db.wiki_page_id('AI 产品信任边界与人机协作设计方法')
    wiki_db.save_page(
        uid,
        existing_id,
        {
            'title': 'AI 产品信任边界与人机协作设计方法',
            'page_type': 'methodology',
            'summary': '现有信任边界词条。',
            'content_md': '## 判断标准与操作步骤\n原有内容 [1]。',
            'key_facts': [],
            'methodology_points': ['模块化'],
            'change_note': '初始',
            'compiler_version': wiki_compiler.COMPILER_PROMPT_VERSION,
            'citations': [{'conversation_id': 'other-cid', 'segment_ids': ['o1']}],
        },
        page_type='methodology',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )

    def fake_invoke(prompt: str):
        if 'Decompose this recording into' in prompt:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'topics': [
                            {'title': 'AI 产品信任边界与人机协作设计方法', 'page_type': 'methodology', 'focus_hint': '信任边界'},
                            {'title': '海外达人营销规模化执行SOP', 'page_type': 'methodology', 'focus_hint': 'KOL/KOC'},
                            {'title': '啊哈 CREATOR', 'page_type': 'entity', 'focus_hint': '双边达人市场'},
                            {'title': 'AI', 'page_type': 'entity'},
                        ]
                    },
                    ensure_ascii=False,
                )
            )
        refs = [int(m) for m in re.findall(r'"ref":\s*(\d+)', prompt)]
        r1, r2, r3 = refs[0], refs[len(refs) // 2], refs[-1]
        is_entity = 'page_type="entity"' in prompt
        title_match = re.search(r'for topic "([^"]+)"', prompt)
        page_title = title_match.group(1) if title_match else '词条'
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': page_title,
                    'page_type': 'entity' if is_entity else 'methodology',
                    'summary': f'{page_title} 核心结论。',
                    'content_md': f'## 核心定位\n内容 [{r1}][{r2}][{r3}]。' if is_entity else f'## 判断标准与操作步骤\n流程 [{r1}][{r2}][{r3}]。',
                    'key_facts': [f'关键指标：[{r2}]'],
                    'methodology_points': [] if is_entity else ['当X成立 -> 执行Y'],
                    'change_note': '同步沉淀',
                    'cited_refs': [r1, r2, r3],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))

    with pytest.raises(ValueError, match='no_wiki_evidence'):
        wiki_compiler.sync_conversation_to_wiki(uid, 'c-empty', firestore_client=db)

    result = wiki_compiler.sync_conversation_to_wiki(uid, 'e6bb6909', max_pages=6, firestore_client=db)
    assert result['compiled_count'] == 3
    assert result['already_up_to_date'] is False
    titles = [p['title'] for p in result['pages']]
    assert titles == ['AI 产品信任边界与人机协作设计方法', '海外达人营销规模化执行SOP', '啊哈 CREATOR']
    assert 'AI' not in titles
    # Existing page was updated in place (version incremented to 2).
    assert result['pages'][0]['id'] == existing_id
    assert result['pages'][0]['version'] == 2
    assert result['primary_page']['id'] == existing_id
    assert len(result['primary_page']['revisions']) == 1


def test_entity_evidence_expands_adjacent_context_window(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-ctx-window'
    segs = [
        {'id': f'seg-{i}', 'speaker_id': 0, 'text': f'背景对话{i}。', 'start': float(i * 10), 'end': float(i * 10 + 9)}
        for i in range(18)
    ]
    segs[14] = {'id': 'seg-14', 'speaker_id': 1, 'text': '哎你这个卖多少钱？目前内测499元。', 'start': 140.0, 'end': 148.0}
    segs[15] = {'id': 'seg-15', 'speaker_id': 0, 'text': '这款AI录音手环已经在量产测试阶段。', 'start': 150.0, 'end': 158.0}
    segs[16] = {'id': 'seg-16', 'speaker_id': 1, 'text': '续航大概20多个小时。', 'start': 160.0, 'end': 168.0}
    db.rows[('users', uid, 'conversations', 'conv-band')] = {
        'id': 'conv-band',
        'status': 'completed',
        'created_at': '2026-12-18T12:46:00+00:00',
        'structured': {'title': '合作交流', 'overview': '录音手环'},
        'transcript_segments': segs,
    }
    _patch_common(monkeypatch)
    monkeypatch.setattr(
        wiki_compiler.cg,
        'get_mobile_graph',
        lambda _uid: {
            'nodes': [
                {
                    'id': 'n-band',
                    'label': 'AI录音手环',
                    'node_type': 'thing',
                    'conversation_sources': [{'conversation_id': 'conv-band', 'segment_ids': ['seg-15']}],
                }
            ],
            'edges': [],
        },
    )
    blocks, _, _, _ = wiki_compiler._gather_evidence(
        uid,
        'AI录音手环',
        node_id='n-band',
        page_type='entity',
        firestore_client=db,
    )
    sids = [b['segment_id'] for b in blocks]
    assert sids == ['seg-14', 'seg-15', 'seg-16']
    assert any('499' in b['text'] for b in blocks)

    # Removed-citation guard stays intact when no graph node matches and prior segment was removed.
    monkeypatch.setattr(wiki_compiler.cg, 'get_mobile_graph', lambda _uid: {'nodes': [], 'edges': []})
    empty_blocks, _, _, _ = wiki_compiler._gather_evidence(
        uid,
        'AI录音手环',
        previous_sources=[{'conversation_id': 'conv-band', 'segment_ids': ['seg-removed']}],
        page_type='entity',
        firestore_client=db,
    )
    assert empty_blocks == []


def test_distill_auto_refreshes_stale_legacy_entity_page(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    db = _FakeFirestore()
    uid = 'uid-stale-entity'
    db.rows[('users', uid, 'conversations', 'conv-band')] = {
        'id': 'conv-band',
        'status': 'completed',
        'created_at': '2026-12-18T12:46:00+00:00',
        'structured': {'title': '手环交流', 'overview': 'AI录音手环'},
        'transcript_segments': [
            {'id': 's1', 'speaker_id': 0, 'text': 'AI录音手环目前内测499元，续航20多个小时。'},
        ],
    }
    _patch_common(monkeypatch)
    page_id = wiki_db.wiki_page_id('录音手环')
    wiki_db.save_page(
        uid,
        page_id,
        {
            'title': '录音手环',
            'page_type': 'entity',
            'summary': '产品被描述为可佩戴录音设备。',
            'content_md': '## 核心定位\n产品被描述为含呼吸增强功能 [1]。',
            'key_facts': [],
            'methodology_points': [],
            'change_note': '旧版',
            'compiler_version': 0,
            'citations': [{'conversation_id': 'conv-band', 'segment_ids': ['s1']}],
            'citation_refs': [{'ref': 1, 'conversation_id': 'conv-band', 'segment_id': 's1'}],
        },
        page_type='entity',
        linked_node_ids=[],
        source_count=1,
        firestore_client=db,
    )
    calls = {'n': 0}

    def fake_invoke(_prompt: str):
        calls['n'] += 1
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': '录音手环',
                    'page_type': 'entity',
                    'summary': '面向个人 IP 创作者的佩戴式自动录音硬件。',
                    'content_md': '## 核心定位\n内测价 499 元，续航 20 多个小时 [1]。',
                    'key_facts': ['内测价：499元 [1]', '续航：20多个小时 [1]'],
                    'methodology_points': [],
                    'change_note': '自动清理旧版元话语',
                    'cited_refs': [1],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    first = wiki_compiler.distill_wiki(uid, max_entity_pages=2, max_methodologies=0, firestore_client=db)
    assert first['compiled_count'] == 1
    assert first['pages'][0]['id'] == page_id
    assert first['pages'][0]['version'] == 2
    assert first['pages'][0]['compiler_version'] == wiki_compiler.COMPILER_PROMPT_VERSION
    assert '被描述为' not in first['pages'][0]['content_md']
    assert calls['n'] == 1

    # Second run is completely idempotent.
    second = wiki_compiler.distill_wiki(uid, max_entity_pages=2, max_methodologies=0, firestore_client=db)
    assert second['compiled_count'] == 0
    assert second['already_up_to_date'] is True
    assert calls['n'] == 1


def test_sync_conversation_runs_compiles_in_parallel_and_preserves_order(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    import threading

    db = _FakeFirestore()
    uid = 'uid-parallel'
    _seed_dec18_long_recording(db, uid, cid='e6bb6909')
    _patch_common(monkeypatch)

    barrier = threading.Barrier(2, timeout=5.0)
    captured_compile_prompts: list[str] = []
    lock = threading.Lock()

    def fake_invoke(prompt: str):
        if 'Decompose this recording into' in prompt:
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'topics': [
                            {'title': '主题甲', 'page_type': 'methodology'},
                            {'title': '主题乙', 'page_type': 'methodology'},
                            {'title': '主题丙', 'page_type': 'entity'},
                        ]
                    },
                    ensure_ascii=False,
                )
            )
        with lock:
            captured_compile_prompts.append(prompt)
        # Prove at least two compile workers execute concurrently.
        try:
            barrier.wait()
        except threading.BrokenBarrierError:
            pass
        refs = [int(m) for m in re.findall(r'"ref":\s*(\d+)', prompt)]
        r1, r2, r3 = refs[0], refs[len(refs) // 2], refs[-1]
        title_match = re.search(r'for topic "([^"]+)"', prompt)
        page_title = title_match.group(1) if title_match else '主题'
        is_entity = 'page_type="entity"' in prompt
        return SimpleNamespace(
            content=json.dumps(
                {
                    'title': page_title,
                    'page_type': 'entity' if is_entity else 'methodology',
                    'summary': f'{page_title} 摘要。',
                    'content_md': f'## 核心定位\n内容 [{r1}][{r2}][{r3}]。' if is_entity else f'## 判断标准与操作步骤\n流程 [{r1}][{r2}][{r3}]。',
                    'key_facts': [],
                    'methodology_points': [] if is_entity else ['当X -> Y'],
                    'change_note': '并发编译',
                    'cited_refs': [r1, r2, r3],
                },
                ensure_ascii=False,
            )
        )

    monkeypatch.setattr(wiki_compiler, 'get_llm', lambda _f: SimpleNamespace(invoke=fake_invoke))
    result = wiki_compiler.sync_conversation_to_wiki(uid, 'e6bb6909', max_pages=3, firestore_client=db)
    assert result['compiled_count'] == 3
    assert [p['title'] for p in result['pages']] == ['主题甲', '主题乙', '主题丙']
    assert captured_compile_prompts
    assert '"QOC" -> "KOC"' in captured_compile_prompts[0]


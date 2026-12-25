"""Unit tests for V1 Personal IP Card: isolation, privacy gate, QR, compiler, SSR & JSON."""

from __future__ import annotations

import json
from copy import deepcopy
from types import SimpleNamespace
from typing import Any

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from database import ip_card as ip_card_db
from models.ip_card import (
    ActivityItem,
    BeyondWorkBlock,
    ExperienceItem,
    IdentityBlock,
    IpCardDraft,
    KeyMetricItem,
    LifeTraitItem,
    OpinionItem,
    SocialLinkItem,
    SpecialtyItem,
    TopicsBlock,
    ValueOrderItem,
)
from routers import ip_card as ip_card_router
from utils.ip_card import compiler as ip_card_compiler
from utils.ip_card.privacy import build_public_views, scan_card_privacy
from utils.ip_card.qr import encode_qr_matrix, render_qr_svg
from utils.other import endpoints as auth


class _FakeSnap:
    def __init__(self, ref: _FakeDocRef, data: dict[str, Any] | None):
        self.reference = ref
        self.id = ref.id
        self._data = deepcopy(data)
        self.exists = data is not None

    def to_dict(self) -> dict[str, Any] | None:
        return deepcopy(self._data)


class _FakeDocRef:
    def __init__(self, db: _FakeFirestore, path: tuple[str, ...]):
        self._db = db
        self.path = path
        self.id = path[-1]

    def collection(self, name: str) -> _FakeCollection:
        return _FakeCollection(self._db, (*self.path, name))

    def get(self, transaction: Any = None) -> _FakeSnap:
        return _FakeSnap(self, self._db.rows.get(self.path))

    def set(self, data: dict[str, Any], merge: bool = False) -> None:
        if merge and self.path in self._db.rows:
            merged = deepcopy(self._db.rows[self.path])
            merged.update(deepcopy(data))
            self._db.rows[self.path] = merged
        else:
            self._db.rows[self.path] = deepcopy(data)

    def delete(self) -> None:
        self._db.rows.pop(self.path, None)


class _FakeCollection:
    def __init__(self, db: _FakeFirestore, path: tuple[str, ...]):
        self._db = db
        self._path = path

    def document(self, doc_id: str) -> _FakeDocRef:
        return _FakeDocRef(self._db, (*self._path, doc_id))


class _FakeTxn:
    def __init__(self, db: _FakeFirestore):
        self._db = db
        self._in_progress = False
        self._read_only = False
        self._max_attempts = 1
        self._id: bytes | None = None

    def _clean_up(self) -> None:
        self._in_progress = False
        self._id = None

    def _reset(self) -> None:
        self._clean_up()

    def _begin(self, retry_id: Any = None) -> None:
        self._in_progress = True
        self._id = b'fake-txn'

    def _commit(self) -> None:
        self._clean_up()

    def _rollback(self) -> None:
        self._clean_up()

    def get(self, ref: _FakeDocRef) -> _FakeSnap:
        return ref.get()

    def set(self, ref: _FakeDocRef, data: dict[str, Any]) -> None:
        ref.set(data)

    def delete(self, ref: _FakeDocRef) -> None:
        ref.delete()


class _FakeFirestore:
    def __init__(self):
        self.rows: dict[tuple[str, ...], dict[str, Any]] = {}

    def collection(self, name: str) -> _FakeCollection:
        return _FakeCollection(self, (name,))

    def transaction(self) -> _FakeTxn:
        return _FakeTxn(self)


def _sample_draft(handle: str = 'alice_ai') -> IpCardDraft:
    return IpCardDraft(
        handle=handle,
        never_mention=['SecretCorp'],
        identity=IdentityBlock(
            display_name='Alice',
            domain_kicker='AI HARDWARE · MEMORY',
            role_headline='AI 硬件产品负责人',
            tagline='把日常对话沉淀成可复利的产品判断',
            bio_paragraphs=['我长期做穿戴式 AI 产品，专注把无感采集变成个人资产。'],
            key_metrics=[KeyMetricItem(id='m1', value='5 年+', label='AI 产品实战', context='从 0 到 1 交付')],
            city='深圳',
            now_focus='打磨 AI 硬件体验',
            looking_for='线下硬件共创伙伴',
            social_links=[
                SocialLinkItem(id='s1', platform='xiaohongshu', label='@alice_notes', value='alice_notes', visibility='public'),
                SocialLinkItem(id='s2', platform='wechat', label='alice_wx_99', value='alice_wx_99', visibility='circle'),
                SocialLinkItem(id='s3', platform='email', label='private@example.com', value='private@example.com', visibility='private'),
            ],
        ),
        specialties=[
            SpecialtyItem(id='sp1', title='AI 硬件产品', proof='从 0 到 1 交付穿戴式语音产品', visibility='public', source_refs=[{'id': 'wiki_1'}]),
            SpecialtyItem(id='sp2', title='商业化定价', proof='圈内交流细节', visibility='circle'),
            SpecialtyItem(id='sp3', title='内部复盘', proof='仅自己看', visibility='private'),
        ],
        experiences=[
            ExperienceItem(id='ex1', title='VocMuse', role='产品负责人', period='2025 – 至今', summary='做会生长的个人记忆层', status='ongoing', visibility='public'),
        ],
        opinions=[
            OpinionItem(id='op1', quote='好名片不是简历，是你敢不敢写下自己的判断', note='观点让人记住你是谁', angle='counter_intuitive', visibility='public'),
            OpinionItem(id='op2', quote='线下见面的信任来自共同经历的场域', note='仅扫码可见观点', angle='insight', visibility='circle'),
        ],
        activities=[
            ActivityItem(id='ac1', name='AGI Playground 深圳站', date='2026-11-20', city='深圳', organizer='Builder Club', role='分享者', takeaway='和 20 位创客聊透了无感录音', verified=True, visibility='public'),
        ],
        beyond_work=BeyondWorkBlock(
            persona_tags=['创造者', '徒步'],
            motto='既要做成事，也要保留自由。',
            value_order=[ValueOrderItem(name='自由', keywords='时间 · 选择权')],
            traits=[LifeTraitItem(id='t1', title='周末上山', detail='用徒步清空脑子')],
        ),
        topics=TopicsBlock(open_to_talk=['AI 硬件', '个人 IP'], can_help=['产品冷启动'], not_interested=['纯外包'], visibility='public'),
    )


@pytest.fixture
def fake_db(monkeypatch):
    db = _FakeFirestore()
    monkeypatch.setattr(ip_card_db, 'get_firestore_client', lambda: db)
    monkeypatch.setattr(ip_card_db, 'run_transactional', lambda client, fn: fn(client.transaction()))
    return db


def _make_client(current_uid: list[str], monkeypatch) -> TestClient:
    app = FastAPI()
    app.include_router(ip_card_router.router)
    app.dependency_overrides[auth.get_current_user_uid] = lambda: current_uid[0]
    monkeypatch.setattr(ip_card_router, 'with_rate_limit', lambda dep, _policy: dep)
    monkeypatch.setattr(ip_card_router.users_db, 'get_user_profile', lambda uid: {'name': 'Alice'})
    # Rebuild a minimal app using auth dependency overrides cleanly (route decorators already ran).
    return TestClient(app)


def test_encrypted_draft_and_round_trip(fake_db):
    draft = _sample_draft()
    ip_card_db.save_draft('uid_1', draft)

    raw_doc = fake_db.rows[('users', 'uid_1', 'ip_card', 'draft')]
    assert 'encrypted_payload' in raw_doc
    assert '把日常对话沉淀成可复利的产品判断' not in json.dumps(raw_doc, ensure_ascii=False, default=str)
    assert 'SecretCorp' not in json.dumps(raw_doc, ensure_ascii=False, default=str)

    loaded = ip_card_db.get_draft('uid_1')
    assert loaded is not None
    assert loaded.handle == 'alice_ai'
    assert loaded.identity.display_name == 'Alice'
    assert loaded.never_mention == ['SecretCorp']


def test_handle_validation_and_reserved_rejection():
    assert ip_card_db.normalize_handle('@Alice_AI-01') == 'alice_ai-01'
    for bad in ('ab', 'admin', 'api', 'v1', '-bad', 'has space', 'a' * 40):
        with pytest.raises(ip_card_db.InvalidHandleError):
            ip_card_db.normalize_handle(bad)


def test_public_snapshot_hard_isolation(fake_db):
    draft = _sample_draft()
    pub, circle = build_public_views(draft)
    ip_card_db.publish_snapshot('uid_secret_123', draft, pub, circle)

    raw_pub = fake_db.rows[('public_profile_cards', 'alice_ai')]
    serialized = json.dumps(raw_pub, ensure_ascii=False, default=str)
    assert 'uid_secret_123' not in serialized
    assert 'source_refs' not in serialized
    assert 'wiki_1' not in serialized
    assert 'SecretCorp' not in serialized
    assert 'locked_by_user' not in serialized
    assert 'risk_flags' not in serialized
    assert draft.circle_token not in serialized
    assert '仅自己看' not in serialized
    assert 'private@example.com' not in serialized

    # public_view must omit circle items; circle_view includes them.
    pub_serialized = json.dumps(raw_pub['public_view'], ensure_ascii=False)
    assert 'alice_wx_99' not in pub_serialized
    assert '商业化定价' not in pub_serialized
    assert '仅扫码可见观点' not in pub_serialized

    circle_serialized = json.dumps(raw_pub['circle_view'], ensure_ascii=False)
    assert 'alice_wx_99' in circle_serialized
    assert '商业化定价' in circle_serialized
    assert '仅扫码可见观点' in circle_serialized


def test_privacy_gate_blocks_blacklist_and_pii():
    draft = _sample_draft()
    draft = draft.model_copy(
        update={
            'identity': draft.identity.model_copy(
                update={'key_metrics': [KeyMetricItem(id='m1', value='5 年+', label='实战'), KeyMetricItem(id='m2', value='200 人', label='团队')]}
            ),
            'specialties': [
                SpecialtyItem(id='sp1', title='曾在 SecretCorp 做架构', proof='联系我 13812345678', visibility='public'),
                SpecialtyItem(id='sp2', title='商业复盘', proof='项目报价 50万元', visibility='public'),
                SpecialtyItem(id='sp3', title='私有备忘', proof='SecretCorp 13812345678', visibility='private'),
            ],
        }
    )
    violations, risk_map = scan_card_privacy(draft)
    codes = {(v.item_id, v.severity, v.code) for v in violations}
    assert ('sp1', 'block', 'never_mention_hit') in codes
    assert ('sp1', 'block', 'pii_detected') in codes
    assert ('sp2', 'warn', 'exact_amount') in codes
    # Ordinary metrics must NOT trigger exact_amount false positives.
    assert all(v.item_id not in {'m1', 'm2'} for v in violations)
    # Private items must never block publishing.
    assert all(v.item_id != 'sp3' for v in violations)
    assert 'never_mention_hit' in risk_map['sp1']
    assert 'pii_detected' in risk_map['sp1']
    assert 'exact_amount' in risk_map['sp2']


def test_compiler_filters_third_party_person_and_preserves_locked(fake_db, monkeypatch):
    # Seed an existing draft with one locked specialty and one blacklist word.
    existing = IpCardDraft(
        handle='bob_dev',
        never_mention=['TopSecretProj'],
        identity=IdentityBlock(display_name='Bob'),
        specialties=[
            SpecialtyItem(id='locked_1', title='我的锁定特长', proof='用户手改绝对不覆盖', locked_by_user=True),
        ],
    )
    ip_card_db.save_draft('uid_bob', existing)

    monkeypatch.setattr(
        ip_card_compiler.memories_db,
        'get_memories',
        lambda uid, limit=150: [
            {'id': 'm1', 'content': '我长期深耕 AI 硬件交互', 'category': 'skills', 'tier': 'long_term', 'attribution': 'user_spoken'},
            {'id': 'm_st', 'content': '周末喜欢去海边长跑和摄影', 'category': 'hobbies', 'tier': 'short_term', 'attribution': 'user_spoken'},
            {'id': 'm2', 'content': '张三说他拿了融资一亿', 'category': 'work', 'tier': 'long_term', 'attribution': 'third_party'},
            {'id': 'm3', 'content': '我做过 TopSecretProj 内部芯片', 'category': 'work', 'tier': 'long_term', 'attribution': 'user_spoken'},
        ],
    )
    monkeypatch.setattr(
        ip_card_compiler.wiki_db,
        'list_pages',
        lambda uid, limit=40: [
            {'id': 'w1', 'page_type': 'methodology', 'title': '极简设计法', 'summary': '少即是多', 'source_count': 4},
            {'id': 'w2', 'page_type': 'person', 'title': '敏感朋友李四', 'summary': '绝不能泄露'},
        ],
    )
    monkeypatch.setattr(
        ip_card_compiler.conversations_db,
        'get_conversations_without_photos',
        lambda uid, **kwargs: [
            {
                'id': 'c1',
                'started_at': '2026-12-20T10:00:00+00:00',
                'structured': {
                    'title': '深圳创客沙龙',
                    'overview': '分享无感交互心得',
                    'highlight_quote': '好硬件应该让人忘记它的存在',
                    'highlight_reason': '反共识表达',
                    'social_worthy': True,
                    'social_angle': 'counter_intuitive',
                    'usefulness_score': 5,
                    'category': 'social',
                },
            }
        ],
    )
    monkeypatch.setattr(ip_card_compiler.goals_db, 'get_user_goals', lambda uid, limit=8: [{'id': 'g1', 'title': '上线个人 IP 名片'}])
    monkeypatch.setattr(ip_card_compiler.daily_summaries_db, 'get_daily_summaries', lambda uid, limit=20: [{'date': '2026-12-20', 'headline': '想透了无感记录的边界', 'overview': '少即是多'}])

    captured_prompts: list[str] = []

    class _FakeLLM:
        def invoke(self, prompt: str):
            captured_prompts.append(prompt)
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'identity': {
                            'domain_kicker': 'AI HARDWARE',
                            'role_headline': 'AI 硬件产品人',
                            'tagline_candidates': ['专业克制版：用验证替代想象', '创作者版：把对话变资产', '社交版：欢迎聊硬件'],
                            'bio_paragraphs': ['我长期做 AI 硬件。'],
                            'key_metrics': [{'value': '5 年+', 'label': '实战', 'context': ''}],
                            'city': '深圳',
                            'now_focus': '做产品',
                            'looking_for': '共创',
                        },
                        'specialties': [{'title': 'AI 生成特长', 'proof': '实战证明'}],
                        'experiences': [{'title': 'VocMuse', 'role': 'Builder', 'period': '2026', 'highlight_result': '上线首版', 'summary': '持续构建', 'status': 'ongoing'}],
                        'opinions': [{'topic_tag': '交互', 'headline': '好硬件应该隐身', 'quote': '好硬件应该让人忘记它的存在', 'example': '戴上手环自然聊完', 'angle': 'counter_intuitive'}],
                        'activities': [{'name': '深圳创客沙龙', 'date': '2026-12-20', 'city': '深圳', 'organizer': '', 'role': '分享者', 'takeaway': '很棒'}],
                        'beyond_work': {'persona_tags': ['长跑', '摄影'], 'motto': '保持自由', 'value_order': [{'name': '自由', 'keywords': '时间'}], 'traits': [{'title': '海边长跑', 'detail': '每周一次'}]},
                        'topics': {'open_to_talk': ['AI 硬件'], 'can_help': ['原型'], 'not_interested': []},
                    },
                    ensure_ascii=False,
                )
            )

    monkeypatch.setattr(ip_card_compiler, 'get_llm', lambda feature: _FakeLLM())
    updated = ip_card_compiler.generate_or_refresh_ip_card('uid_bob', mode='initial')

    assert captured_prompts
    prompt = captured_prompts[0]
    assert '张三说他拿了融资一亿' not in prompt
    assert 'TopSecretProj' not in prompt
    assert '敏感朋友李四' not in prompt
    assert '极简设计法' in prompt
    assert '周末喜欢去海边长跑和摄影' in prompt
    assert '想透了无感记录的边界' in prompt
    assert updated.identity.tagline == '用验证替代想象'
    assert not any('专业克制版' in c for c in updated.identity.tagline_candidates)
    assert updated.beyond_work.motto == '保持自由'
    assert any(s.id == 'locked_1' and s.title == '我的锁定特长' for s in updated.specialties)
    assert any(s.title == 'AI 生成特长' for s in updated.specialties)

    # Refresh mode must NOT overwrite draft; instead appends to inbox_suggestions.
    class _FakeRefreshLLM:
        def invoke(self, prompt: str):
            return SimpleNamespace(
                content=json.dumps(
                    {
                        'specialties': [{'title': '全新发现特长', 'proof': '来自新对话'}],
                        'opinions': [{'quote': '一条新观点金句', 'note': '展开', 'angle': 'insight'}],
                    },
                    ensure_ascii=False,
                )
            )

    monkeypatch.setattr(ip_card_compiler, 'get_llm', lambda feature: _FakeRefreshLLM())
    refreshed = ip_card_compiler.generate_or_refresh_ip_card('uid_bob', mode='refresh')
    assert all(s.title != '全新发现特长' for s in refreshed.specialties)
    assert any(s.item.get('title') == '全新发现特长' for s in refreshed.inbox_suggestions)
    assert any(s.item.get('quote') == '一条新观点金句' for s in refreshed.inbox_suggestions)


def test_qr_encoder_matrix_and_svg():
    short_url = 'https://example.com/u/alice_ai'
    matrix = encode_qr_matrix(short_url, quiet_zone=2)
    n = len(matrix)
    assert n >= 25
    assert all(len(row) == n for row in matrix)
    # Check 2-module quiet zone around edges.
    assert matrix[0] == '0' * n
    assert matrix[-1] == '0' * n
    # Top-left finder corner (offset by quiet zone = 2).
    assert matrix[2][2:9] == '1111111'
    assert matrix[8][2:9] == '1111111'

    long_url = 'https://example.com/u/alice_very_long_handle?pass=AbCdEfGhIjKlMnOpQrStUvWx'
    svg = render_qr_svg(long_url, size_px=160)
    assert svg.startswith('<svg')
    assert svg.endswith('</svg>')
    assert '<path d="M' in svg


def test_public_base_url_prefers_origin_and_forwarded_headers(monkeypatch):
    monkeypatch.delenv('IP_CARD_PUBLIC_BASE_URL', raising=False)
    monkeypatch.delenv('HOLLAMUSE_API_ORIGIN', raising=False)
    monkeypatch.delenv('BASE_API_URL', raising=False)
    monkeypatch.setenv('HOLLAMUSE_STORAGE_BASE_URL', 'https://api.hollamuse.com/hollamuse/media')

    class _Req:
        headers = {'x-forwarded-proto': 'https', 'x-forwarded-host': 'proxy.example.com'}
        base_url = 'http://127.0.0.1:8080/'

    assert ip_card_router._public_base_url(_Req()) == 'https://api.hollamuse.com'  # type: ignore[arg-type]

    monkeypatch.delenv('HOLLAMUSE_STORAGE_BASE_URL', raising=False)
    assert ip_card_router._public_base_url(_Req()) == 'https://proxy.example.com'  # type: ignore[arg-type]

    monkeypatch.setenv('HOLLAMUSE_API_ORIGIN', 'https://origin.hollamuse.com/')
    assert ip_card_router._public_base_url(_Req()) == 'https://origin.hollamuse.com'  # type: ignore[arg-type]


def test_ssr_json_circle_token_rotation_conflict_and_unpublish(fake_db, monkeypatch):
    current_uid = ['uid_alice']
    client = _make_client(current_uid, monkeypatch)

    # Save valid draft for Alice.
    draft = _sample_draft('alice_ssr')
    ip_card_db.save_draft('uid_alice', draft)

    # Publish succeeds.
    resp = client.post('/v1/ip-card/publish', json={'handle': 'alice_ssr'})
    assert resp.status_code == 200
    body = resp.json()
    circle_token = body['draft']['circle_token']
    assert body['draft']['status'] == 'published'

    # Public JSON strictly exposes public_view only.
    json_resp = client.get('/u/alice_ssr.json')
    assert json_resp.status_code == 200
    json_data = json_resp.json()
    assert json_data['handle'] == 'alice_ssr'
    assert json_data['view_scope'] == 'public'
    assert 'alice_wx_99' not in json.dumps(json_data, ensure_ascii=False)
    assert '仅自己看' not in json.dumps(json_data, ensure_ascii=False)
    assert 'uid_alice' not in json.dumps(json_data, ensure_ascii=False)

    # Public HTML renders editorial SSR with OG meta & inline SVG, omitting circle/private items.
    html_resp = client.get('/u/alice_ssr')
    assert html_resp.status_code == 200
    assert html_resp.headers['cache-control'] == 'public, max-age=60'
    html = html_resp.text
    assert 'property="og:title"' in html
    assert 'application/ld+json' in html
    assert 'toggleTheme()' in html
    assert '写在履历之外' in html
    assert 'VALUE ORDER' in html
    assert '5 年+' in html
    assert '<svg' in html
    assert 'PUBLIC' in html
    assert 'AGI Playground 深圳站' in html
    assert 'alice_wx_99' not in html
    assert '商业化定价' not in html

    # Valid ?pass= unlocks circle view with private no-store caching.
    circle_resp = client.get(f'/u/alice_ssr?pass={circle_token}')
    assert circle_resp.status_code == 200
    assert circle_resp.headers['cache-control'] == 'private, no-store'
    assert 'CIRCLE' in circle_resp.text
    assert 'alice_wx_99' in circle_resp.text
    assert '商业化定价' in circle_resp.text
    assert '仅自己看' not in circle_resp.text

    # Invalid ?pass= falls back safely to public view only.
    bad_pass = client.get('/u/alice_ssr?pass=wrong_token')
    assert bad_pass.status_code == 200
    assert 'PUBLIC' in bad_pass.text
    assert 'alice_wx_99' not in bad_pass.text

    # Rotate circle token invalidates old token immediately.
    rot = client.post('/v1/ip-card/rotate-circle-token')
    assert rot.status_code == 200
    new_token = rot.json()['draft']['circle_token']
    assert new_token != circle_token
    assert 'PUBLIC' in client.get(f'/u/alice_ssr?pass={circle_token}').text
    assert 'CIRCLE' in client.get(f'/u/alice_ssr?pass={new_token}').text

    # Another user cannot claim Alice's handle (409).
    current_uid[0] = 'uid_eve'
    ip_card_db.save_draft('uid_eve', _sample_draft('alice_ssr'))
    conflict = client.post('/v1/ip-card/publish', json={'handle': 'alice_ssr'})
    assert conflict.status_code == 409

    # Privacy blocker prevents publish even when allow_soft_warnings=True.
    bad_draft = _sample_draft('eve_card').model_copy(
        update={'specialties': [SpecialtyItem(id='x1', title='泄密 13900001111', visibility='public')]}
    )
    ip_card_db.save_draft('uid_eve', bad_draft)
    blocked = client.post('/v1/ip-card/publish', json={'handle': 'eve_card', 'allow_soft_warnings': True})
    assert blocked.status_code == 422
    assert blocked.json()['detail']['code'] == 'privacy_blocked'

    # Alice unpublishes -> both HTML and JSON immediately return 404.
    current_uid[0] = 'uid_alice'
    unpub = client.post('/v1/ip-card/unpublish')
    assert unpub.status_code == 200
    assert client.get('/u/alice_ssr.json').status_code == 404
    assert client.get('/u/alice_ssr').status_code == 404

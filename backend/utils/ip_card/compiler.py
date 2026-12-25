"""AI cold-start & incremental nomination compiler for Personal IP Cards.

Enforces hard code-level privacy filters BEFORE any LLM prompt is constructed:
- Excludes ``third_party`` memories and deleted/invalidated memories.
- Excludes ``person`` Wiki pages so contacts' data never leaks into user IP cards.
- Strips any source snippet containing a user ``never_mention`` term before prompting.
- Preserves ``locked_by_user == True`` fields and items on re-compile.
- In ``refresh`` mode, appends newly discovered items to ``inbox_suggestions`` without
  overwriting existing draft blocks.
"""

from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Literal

from database import conversations as conversations_db
from database import goals as goals_db
from database import ip_card as ip_card_db
from database import memories as memories_db
from database import wiki as wiki_db
from models.ip_card import (
    ActivityItem,
    ExperienceItem,
    IdentityBlock,
    InboxSuggestion,
    IpCardDraft,
    OpinionAngle,
    OpinionItem,
    SpecialtyItem,
    TopicsBlock,
    utc_now_iso,
)
from utils.ip_card.privacy import apply_risk_flags, scan_card_privacy
from utils.llm.clients import get_llm
from utils.llm.highlight_distillation import is_meta_summary_text
from utils.llm.usage_tracker import Features, track_usage

logger = logging.getLogger(__name__)

_ACTIVITY_KEYWORDS = (
    '沙龙',
    '活动',
    '黑客松',
    '分享',
    '峰会',
    '聚会',
    '论坛',
    '工作坊',
    '读书会',
    '路演',
    'meetup',
    'workshop',
    'hackathon',
    'conference',
    'summit',
    'salon',
    'demo day',
)
_VALID_ANGLES = frozenset({'counter_intuitive', 'case_study', 'pain_point', 'playbook', 'emotion_story', 'insight'})
_JSON_BLOCK_RE = re.compile(r'\{[\s\S]*\}')
_MAX_INBOX_ITEMS = 12


def _contains_blacklisted(text: str, blacklist: list[str]) -> bool:
    if not text or not blacklist:
        return False
    lowered = text.casefold()
    return any(term.strip() and term.strip().casefold() in lowered for term in blacklist)


def _memory_is_user_owned(raw: dict[str, Any]) -> bool:
    if raw.get('deleted'):
        return False
    status = str(raw.get('status') or '').strip().lower()
    if status in {'invalidated', 'rejected', 'archived', 'superseded'}:
        return False
    for attr_value in (
        raw.get('attribution'),
        raw.get('subject_attribution'),
        (raw.get('capture_context') or {}).get('attribution') if isinstance(raw.get('capture_context'), dict) else None,
    ):
        if str(attr_value or '').strip().lower() == 'third_party':
            return False
    tier = str(raw.get('tier') or '').strip().lower()
    manually_added = bool(raw.get('manually_added'))
    if tier and tier not in {'long_term', 'short_term'}:
        return False
    if tier == 'short_term' and not manually_added:
        return False
    return True


def _format_date(value: Any) -> str:
    if isinstance(value, datetime):
        return value.strftime('%Y-%m-%d')
    if isinstance(value, str) and len(value) >= 10:
        return value[:10]
    return ''


def _collect_filtered_evidence(uid: str, blacklist: list[str]) -> dict[str, list[dict[str, Any]]]:
    """Collect hard-filtered, blacklist-scrubbed source evidence across 4 stores."""
    memories_out: list[dict[str, Any]] = []
    try:
        raw_memories = memories_db.get_memories(uid, limit=80)
    except Exception:
        logger.exception('ip_card: failed to read memories')
        raw_memories = []
    for m in raw_memories or []:
        if not isinstance(m, dict) or not _memory_is_user_owned(m):
            continue
        content = str(m.get('content') or '').strip()
        if not content or _contains_blacklisted(content, blacklist):
            continue
        memories_out.append(
            {
                'id': str(m.get('id') or ''),
                'category': str(m.get('category') or ''),
                'content': content[:260],
                'manually_added': bool(m.get('manually_added')),
            }
        )

    wiki_out: list[dict[str, Any]] = []
    try:
        raw_wiki = wiki_db.list_pages(uid, limit=40)
    except Exception:
        logger.exception('ip_card: failed to read wiki pages')
        raw_wiki = []
    for p in raw_wiki or []:
        if not isinstance(p, dict):
            continue
        page_type = str(p.get('page_type') or 'entity').strip().lower()
        # Explicitly exclude person pages so friends/clients never leak into user IP card.
        if page_type == 'person':
            continue
        if page_type not in {'methodology', 'project', 'entity'}:
            continue
        title = str(p.get('title') or '').strip()
        summary = str(p.get('summary') or '').strip()
        if not title or _contains_blacklisted(f'{title} {summary}', blacklist):
            continue
        wiki_out.append(
            {
                'id': str(p.get('id') or ''),
                'page_type': page_type,
                'title': title[:80],
                'summary': summary[:260],
                'source_count': int(p.get('source_count') or 0),
                'points': [str(pt)[:120] for pt in (p.get('methodology_points') or [])[:3] if not _contains_blacklisted(str(pt), blacklist)],
            }
        )

    highlights_out: list[dict[str, Any]] = []
    activities_out: list[dict[str, Any]] = []
    since = datetime.now(timezone.utc) - timedelta(days=60)
    try:
        raw_convos = conversations_db.get_conversations_without_photos(
            uid,
            limit=60,
            offset=0,
            include_discarded=False,
            statuses=['completed'],
            start_date=since,
            list_fields_only=False,
        )
    except Exception:
        logger.exception('ip_card: failed to read recent conversations')
        raw_convos = []
    for conv in raw_convos or []:
        if not isinstance(conv, dict):
            continue
        conv_id = str(conv.get('id') or '')
        structured = conv.get('structured') if isinstance(conv.get('structured'), dict) else {}
        title = str(structured.get('title') or '').strip()
        overview = str(structured.get('overview') or '').strip()
        quote = str(structured.get('highlight_quote') or '').strip()
        reason = str(structured.get('highlight_reason') or '').strip()
        social_worthy = structured.get('social_worthy')
        angle = str(structured.get('social_angle') or 'insight').strip()
        if angle not in _VALID_ANGLES:
            angle = 'insight'
        score = int(structured.get('usefulness_score') or 0) if str(structured.get('usefulness_score') or '').isdigit() else 0

        if quote and social_worthy is not False and not is_meta_summary_text(quote):
            if not _contains_blacklisted(f'{quote} {reason}', blacklist):
                highlights_out.append(
                    {
                        'id': conv_id,
                        'quote': quote[:220],
                        'note': reason[:180],
                        'angle': angle,
                        'score': score,
                        'date': _format_date(conv.get('started_at') or conv.get('created_at')),
                    }
                )

        combined = f'{title} {overview}'.casefold()
        category = str(structured.get('category') or '').strip().lower()
        looks_like_event = any(kw in combined for kw in _ACTIVITY_KEYWORDS) or category == 'social'
        if looks_like_event and title and not _contains_blacklisted(f'{title} {overview}', blacklist):
            geo = conv.get('geolocation') if isinstance(conv.get('geolocation'), dict) else {}
            city = str(geo.get('city') or geo.get('address') or '').strip()[:40]
            activities_out.append(
                {
                    'id': conv_id,
                    'title': title[:100],
                    'overview': overview[:200],
                    'date': _format_date(conv.get('started_at') or conv.get('created_at')),
                    'city': city,
                }
            )

    goals_out: list[dict[str, Any]] = []
    try:
        raw_goals = goals_db.get_user_goals(uid, limit=10)
    except Exception:
        logger.exception('ip_card: failed to read goals')
        raw_goals = []
    for g in raw_goals or []:
        if not isinstance(g, dict):
            continue
        title = str(g.get('title') or '').strip()
        desc = str(g.get('description') or '').strip()
        if title and not _contains_blacklisted(f'{title} {desc}', blacklist):
            goals_out.append({'id': str(g.get('id') or ''), 'title': title[:100], 'description': desc[:160]})

    highlights_out.sort(key=lambda h: (int(h.get('score') or 0), str(h.get('date') or '')), reverse=True)
    return {
        'memories': memories_out[:36],
        'wiki': wiki_out[:20],
        'highlights': highlights_out[:18],
        'activities': activities_out[:12],
        'goals': goals_out[:8],
    }


def _parse_json_object(raw_content: Any) -> dict[str, Any]:
    text = raw_content if isinstance(raw_content, str) else json.dumps(raw_content, ensure_ascii=False)
    text = text.strip()
    if text.startswith('```'):
        text = re.sub(r'^```(?:json)?\s*', '', text)
        text = re.sub(r'\s*```$', '', text)
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict):
            return parsed
    except json.JSONDecodeError:
        pass
    match = _JSON_BLOCK_RE.search(text)
    if not match:
        raise ValueError('no_json_object_in_llm_output')
    parsed = json.loads(match.group(0))
    if not isinstance(parsed, dict):
        raise ValueError('llm_output_not_dict')
    return parsed


def _build_prompt(evidence: dict[str, list[dict[str, Any]]], display_name: str) -> str:
    return (
        '你是一位极简浅色杂志风格的个人 IP 编辑。请严格基于下面给出的「本人已过滤素材」，'
        '为用户起草一份对外可展示、有真实质感、像本人说话的【个人 IP 名片】JSON。\n\n'
        '硬性要求：\n'
        '1. 语言跟随素材主语言（中文为主时全部使用简体中文）。\n'
        '2. 严禁出现会议纪要口吻（如“讨论了”“录音中提到”“会议复盘”“材料指出”）。\n'
        '3. 自动脱敏：把第三方真实人名、未公开公司/客户名、具体保密报价泛化处理（例如“某头部硬件团队”）。\n'
        '4. 绝不编造素材里没有的履历、数字或头衔。\n'
        '5. tagline_candidates 必须给出 3 个不同风格的一句话定位：[专业克制版, 创作者锋芒版, 轻松社交破冰版]。\n'
        '6. angle 只能取: counter_intuitive, case_study, pain_point, playbook, emotion_story, insight。\n'
        '7. 仅返回合法 JSON 对象，结构如下：\n'
        '{\n'
        '  "identity": {"tagline_candidates": ["...","...","..."], "city": "", "now_focus": "", "looking_for": ""},\n'
        '  "specialties": [{"title": "能力短标题", "proof": "一句话实战证明", "source_id": ""}],\n'
        '  "experiences": [{"title": "项目/经历", "role": "", "period": "", "summary": "", "status": "ongoing|past", "source_id": ""}],\n'
        '  "opinions": [{"quote": "锋利观点金句", "note": "一句展开", "angle": "insight", "source_id": ""}],\n'
        '  "activities": [{"name": "活动名", "date": "YYYY-MM-DD", "city": "", "organizer": "", "role": "参与者", "takeaway": "", "source_id": ""}],\n'
        '  "topics": {"open_to_talk": ["..."], "can_help": ["..."], "not_interested": ["..."]}\n'
        '}\n'
        f'用户昵称：{display_name or "未填写"}\n'
        f'素材：\n{json.dumps(evidence, ensure_ascii=False)}'
    )


def _deterministic_fallback_payload(evidence: dict[str, list[dict[str, Any]]], display_name: str) -> dict[str, Any]:
    """Deterministic zero-LLM fallback when the model call fails or returns invalid JSON."""
    methodologies = [p for p in evidence['wiki'] if p.get('page_type') == 'methodology']
    projects = [p for p in evidence['wiki'] if p.get('page_type') in {'project', 'entity'}]

    specialties = [
        {
            'title': str(p['title'])[:40],
            'proof': str(p['summary'] or (p['points'][0] if p.get('points') else ''))[:160],
            'source_id': str(p.get('id') or ''),
        }
        for p in methodologies[:5]
    ]
    if not specialties:
        for m in evidence['memories'][:4]:
            if m.get('category') in {'skills', 'work', 'learnings', 'workflow', 'core', 'interesting'}:
                specialties.append({'title': m['content'][:24], 'proof': m['content'][:120], 'source_id': m['id']})

    experiences = [
        {
            'title': str(p['title'])[:60],
            'role': '',
            'period': '',
            'summary': str(p['summary'])[:200],
            'status': 'ongoing',
            'source_id': str(p.get('id') or ''),
        }
        for p in projects[:4]
    ]

    opinions = [
        {
            'quote': str(h['quote'])[:160],
            'note': str(h.get('note') or '')[:140],
            'angle': h.get('angle') if h.get('angle') in _VALID_ANGLES else 'insight',
            'source_id': str(h.get('id') or ''),
        }
        for h in evidence['highlights'][:5]
    ]

    activities = [
        {
            'name': str(a['title'])[:80],
            'date': str(a.get('date') or ''),
            'city': str(a.get('city') or ''),
            'organizer': '',
            'role': '参与者',
            'takeaway': str(a.get('overview') or '')[:120],
            'source_id': str(a.get('id') or ''),
        }
        for a in evidence['activities'][:4]
    ]

    now_focus = str(evidence['goals'][0]['title'])[:120] if evidence['goals'] else ''
    top_topics = [s['title'] for s in specialties[:3]] + [e['title'] for e in experiences[:2]]
    name_label = display_name or '我'
    return {
        'identity': {
            'tagline_candidates': [
                f'{name_label} · 聚焦 {top_topics[0]}' if top_topics else '持续记录与创造的实践者',
                '把真实对话与经历，沉淀成长期复利',
                '欢迎聊有趣的项目、产品与生活灵感',
            ],
            'city': '',
            'now_focus': now_focus,
            'looking_for': '',
        },
        'specialties': specialties,
        'experiences': experiences,
        'opinions': opinions,
        'activities': activities,
        'topics': {
            'open_to_talk': top_topics[:5],
            'can_help': [s['title'] for s in specialties[:3]],
            'not_interested': [],
        },
    }


def _invoke_compiler_llm(uid: str, evidence: dict[str, list[dict[str, Any]]], display_name: str) -> dict[str, Any]:
    prompt = _build_prompt(evidence, display_name)
    try:
        with track_usage(uid, Features.PERSONA):
            response = get_llm('knowledge_graph').invoke(prompt)
        return _parse_json_object(getattr(response, 'content', response))
    except Exception:
        logger.warning('ip_card compiler LLM failed; using deterministic fallback', exc_info=True)
        return _deterministic_fallback_payload(evidence, display_name)


def _norm_key(text: str) -> str:
    return re.sub(r'\s+', '', (text or '').strip().casefold())


def _build_items(payload: dict[str, Any]) -> tuple[list[SpecialtyItem], list[ExperienceItem], list[OpinionItem], list[ActivityItem]]:
    specialties: list[SpecialtyItem] = []
    for raw in (payload.get('specialties') or [])[:8]:
        if not isinstance(raw, dict):
            continue
        title = str(raw.get('title') or '').strip()
        if not title:
            continue
        src = str(raw.get('source_id') or '').strip()
        specialties.append(
            SpecialtyItem(
                title=title[:80],
                proof=str(raw.get('proof') or '').strip()[:240],
                source_refs=[{'id': src}] if src else [],
            )
        )

    experiences: list[ExperienceItem] = []
    for raw in (payload.get('experiences') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        title = str(raw.get('title') or '').strip()
        if not title:
            continue
        status_raw = str(raw.get('status') or 'ongoing').strip().lower()
        status = 'past' if status_raw == 'past' else 'ongoing'
        src = str(raw.get('source_id') or '').strip()
        experiences.append(
            ExperienceItem(
                title=title[:100],
                role=str(raw.get('role') or '').strip()[:80],
                period=str(raw.get('period') or '').strip()[:60],
                summary=str(raw.get('summary') or '').strip()[:360],
                status=status,
                source_refs=[{'id': src}] if src else [],
            )
        )

    opinions: list[OpinionItem] = []
    for raw in (payload.get('opinions') or [])[:8]:
        if not isinstance(raw, dict):
            continue
        quote = str(raw.get('quote') or '').strip()
        if not quote:
            continue
        angle_raw = str(raw.get('angle') or 'insight').strip()
        angle: OpinionAngle = angle_raw if angle_raw in _VALID_ANGLES else 'insight'  # type: ignore[assignment]
        src = str(raw.get('source_id') or '').strip()
        opinions.append(
            OpinionItem(
                quote=quote[:280],
                note=str(raw.get('note') or '').strip()[:240],
                angle=angle,
                source_refs=[{'id': src}] if src else [],
            )
        )

    activities: list[ActivityItem] = []
    for raw in (payload.get('activities') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        name = str(raw.get('name') or '').strip()
        if not name:
            continue
        src = str(raw.get('source_id') or '').strip()
        activities.append(
            ActivityItem(
                name=name[:120],
                date=str(raw.get('date') or '').strip()[:40],
                city=str(raw.get('city') or '').strip()[:60],
                organizer=str(raw.get('organizer') or '').strip()[:80],
                role=str(raw.get('role') or '参与者').strip()[:40] or '参与者',
                takeaway=str(raw.get('takeaway') or '').strip()[:240],
                verified=False,
                source_refs=[{'id': src}] if src else [],
            )
        )

    return specialties, experiences, opinions, activities


def _merge_keeping_locked(existing: list[Any], generated: list[Any], key_fn: Any) -> list[Any]:
    locked = [item for item in existing if getattr(item, 'locked_by_user', False)]
    seen = {_norm_key(key_fn(item)) for item in locked}
    merged = list(locked)
    for item in generated:
        k = _norm_key(key_fn(item))
        if not k or k in seen:
            continue
        seen.add(k)
        merged.append(item)
    return merged


def _append_inbox_suggestions(
    draft: IpCardDraft,
    gen_specs: list[SpecialtyItem],
    gen_exps: list[ExperienceItem],
    gen_ops: list[OpinionItem],
    gen_acts: list[ActivityItem],
) -> list[InboxSuggestion]:
    existing_inbox = list(draft.inbox_suggestions)
    seen_sug = {
        (s.target_block, _norm_key(str(s.item.get('title') or s.item.get('quote') or s.item.get('name') or '')))
        for s in existing_inbox
    }
    additions: list[InboxSuggestion] = []

    specs_keys = {_norm_key(i.title) for i in draft.specialties}
    for item in gen_specs:
        k = _norm_key(item.title)
        if k and k not in specs_keys and ('specialties', k) not in seen_sug:
            additions.append(
                InboxSuggestion(
                    target_block='specialties',
                    item=item.model_dump(mode='json'),
                    reason='从你的 Wiki 方法论与长期记忆中发现新特长',
                )
            )
            seen_sug.add(('specialties', k))

    ops_keys = {_norm_key(i.quote) for i in draft.opinions}
    for item in gen_ops:
        k = _norm_key(item.quote)
        if k and k not in ops_keys and ('opinions', k) not in seen_sug:
            additions.append(
                InboxSuggestion(
                    target_block='opinions',
                    item=item.model_dump(mode='json'),
                    reason='从近期高分表达中提炼出一条新观点',
                )
            )
            seen_sug.add(('opinions', k))

    exps_keys = {_norm_key(i.title) for i in draft.experiences}
    for item in gen_exps:
        k = _norm_key(item.title)
        if k and k not in exps_keys and ('experiences', k) not in seen_sug:
            additions.append(
                InboxSuggestion(
                    target_block='experiences',
                    item=item.model_dump(mode='json'),
                    reason='从你的项目页中发现新经历',
                )
            )
            seen_sug.add(('experiences', k))

    acts_keys = {_norm_key(i.name) for i in draft.activities}
    for item in gen_acts:
        k = _norm_key(item.name)
        if k and k not in acts_keys and ('activities', k) not in seen_sug:
            additions.append(
                InboxSuggestion(
                    target_block='activities',
                    item=item.model_dump(mode='json'),
                    reason='检测到一场疑似线下活动或分享',
                )
            )
            seen_sug.add(('activities', k))

    combined = [*existing_inbox, *additions[:8]]
    return combined[-_MAX_INBOX_ITEMS:]


def generate_or_refresh_ip_card(
    uid: str,
    *,
    mode: Literal['initial', 'refresh'] = 'initial',
    display_name_hint: str = '',
    firestore_client: Any = None,
) -> IpCardDraft:
    """Compile or incrementally refresh the user's encrypted IP card draft."""
    existing = ip_card_db.get_draft(uid, firestore_client=firestore_client)
    draft = existing or IpCardDraft(
        handle=ip_card_db.suggest_default_handle(uid, display_name_hint),
        identity=IdentityBlock(display_name=display_name_hint),
    )
    if not draft.handle:
        draft = draft.model_copy(update={'handle': ip_card_db.suggest_default_handle(uid, draft.identity.display_name or display_name_hint)})

    effective_name = draft.identity.display_name or display_name_hint
    evidence = _collect_filtered_evidence(uid, draft.never_mention)
    if not any(evidence.values()):
        raise ValueError('no_ip_card_evidence')

    payload = _invoke_compiler_llm(uid, evidence, effective_name)
    gen_specs, gen_exps, gen_ops, gen_acts = _build_items(payload)

    now_iso = utc_now_iso()
    if mode == 'refresh' and existing is not None:
        new_inbox = _append_inbox_suggestions(draft, gen_specs, gen_exps, gen_ops, gen_acts)
        # Keep existing identity/blocks completely untouched on refresh.
        updated = draft.model_copy(
            update={
                'inbox_suggestions': new_inbox,
                'last_compiled_at': now_iso,
            }
        )
    else:
        raw_ident = payload.get('identity') if isinstance(payload.get('identity'), dict) else {}
        candidates = [
            str(c).strip()[:160]
            for c in (raw_ident.get('tagline_candidates') or [])
            if isinstance(c, str) and str(c).strip()
        ][:3]
        ident = draft.identity
        new_ident = ident.model_copy(
            update={
                'display_name': ident.display_name or effective_name,
                'tagline': ident.tagline or (candidates[0] if candidates else ''),
                'tagline_candidates': candidates or ident.tagline_candidates,
                'city': ident.city or str(raw_ident.get('city') or '').strip()[:80],
                'now_focus': ident.now_focus or str(raw_ident.get('now_focus') or '').strip()[:240],
                'looking_for': ident.looking_for or str(raw_ident.get('looking_for') or '').strip()[:240],
            }
        )

        raw_topics = payload.get('topics') if isinstance(payload.get('topics'), dict) else {}
        if draft.topics.locked_by_user:
            new_topics = draft.topics
        else:
            new_topics = TopicsBlock(
                open_to_talk=[str(x).strip()[:40] for x in (raw_topics.get('open_to_talk') or []) if str(x).strip()][:8],
                can_help=[str(x).strip()[:40] for x in (raw_topics.get('can_help') or []) if str(x).strip()][:8],
                not_interested=[
                    str(x).strip()[:40] for x in (raw_topics.get('not_interested') or []) if str(x).strip()
                ][:6],
                visibility=draft.topics.visibility,
                locked_by_user=False,
            )

        updated = draft.model_copy(
            update={
                'identity': new_ident,
                'specialties': _merge_keeping_locked(draft.specialties, gen_specs, lambda i: i.title),
                'experiences': _merge_keeping_locked(draft.experiences, gen_exps, lambda i: i.title),
                'opinions': _merge_keeping_locked(draft.opinions, gen_ops, lambda i: i.quote),
                'activities': _merge_keeping_locked(draft.activities, gen_acts, lambda i: i.name),
                'topics': new_topics,
                'last_compiled_at': now_iso,
            }
        )

    _violations, risk_map = scan_card_privacy(updated)
    updated = apply_risk_flags(updated, risk_map)
    return ip_card_db.save_draft(uid, updated, firestore_client=firestore_client)

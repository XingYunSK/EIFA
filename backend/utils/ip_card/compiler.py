"""2-Stage Magazine Editorial Compiler for Personal IP Cards (V1.5).

Key guarantees:
- Includes BOTH ``long_term`` and non-deleted, non-``third_party`` ``short_term``
  memories so single-host deployments without a Dream promotion worker still
  surface career, hobby, lifestyle, and value signals.
- Pulls full Wiki excerpts (strictly excluding ``person`` pages), Daily Summaries,
  and 120-day completed conversations.
- Scrubs user ``never_mention`` terms BEFORE calling any LLM.
- Runs Stage 1 (Chief Editor synthesis) + Stage 2 (Senior Copy Editor polish pass)
  + deterministic prefix sanitizer to eliminate style-label leaks, micro-SOPs,
  and cross-section repetition.
"""

from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Literal

from database import conversations as conversations_db
from database import daily_summaries as daily_summaries_db
from database import goals as goals_db
from database import ip_card as ip_card_db
from database import memories as memories_db
from database import wiki as wiki_db
from models.ip_card import (
    ActivityItem,
    BeyondWorkBlock,
    ExperienceItem,
    IdentityBlock,
    InboxSuggestion,
    IpCardDraft,
    KeyMetricItem,
    LifeTraitItem,
    OpinionAngle,
    OpinionItem,
    SpecialtyItem,
    TopicsBlock,
    ValueOrderItem,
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
    '圆桌',
    '评审',
    '演讲',
    'meetup',
    'workshop',
    'hackathon',
    'conference',
    'summit',
    'salon',
    'demo day',
)
_LIFE_CATEGORIES = frozenset({'hobbies', 'lifestyle', 'interests', 'interesting', 'habits'})
_VALID_ANGLES = frozenset({'counter_intuitive', 'case_study', 'pain_point', 'playbook', 'emotion_story', 'insight'})
_JSON_BLOCK_RE = re.compile(r'\{[\s\S]*\}')
_STYLE_LABEL_PREFIX_RE = re.compile(
    r'^\s*(?:【[^】]{1,12}】\s*)?'
    r'(?:专业克制版|创作者锋芒版|轻松社交破冰版|轻松社交版|专业版|创作者版|社交版|克制版|锋芒版|破冰版|'
    r'Professional|Creator|Casual|Option\s*\d+)\s*[:：\-—|·]\s*',
    re.IGNORECASE,
)
_MAX_INBOX_ITEMS = 12


def _strip_style_prefix(text: str) -> str:
    cleaned = (text or '').strip()
    if not cleaned:
        return ''
    for _ in range(2):
        next_cleaned = _STYLE_LABEL_PREFIX_RE.sub('', cleaned).strip()
        if next_cleaned == cleaned:
            break
        cleaned = next_cleaned
    return cleaned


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
    if tier and tier not in {'long_term', 'short_term'}:
        return False
    return True


def _format_date(value: Any) -> str:
    if isinstance(value, datetime):
        return value.strftime('%Y-%m-%d')
    if isinstance(value, str) and len(value) >= 10:
        return value[:10]
    return ''


def _collect_filtered_evidence(uid: str, blacklist: list[str]) -> dict[str, list[dict[str, Any]]]:
    """Collect balanced, blacklist-scrubbed source evidence across 5 stores."""
    work_memories: list[dict[str, Any]] = []
    life_memories: list[dict[str, Any]] = []
    try:
        raw_memories = memories_db.get_memories(uid, limit=150)
    except Exception:
        logger.exception('ip_card: failed to read memories')
        raw_memories = []

    def _mem_priority(m: dict[str, Any]) -> tuple[int, int, str]:
        is_lt = 1 if str(m.get('tier') or '').lower() == 'long_term' else 0
        is_man = 1 if m.get('manually_added') else 0
        return (is_lt, is_man, str(m.get('updated_at') or m.get('created_at') or ''))

    sorted_memories = sorted((m for m in (raw_memories or []) if isinstance(m, dict)), key=_mem_priority, reverse=True)
    for m in sorted_memories:
        if not _memory_is_user_owned(m):
            continue
        content = str(m.get('content') or '').strip()
        if not content or _contains_blacklisted(content, blacklist):
            continue
        cat = str(m.get('category') or '').strip().lower()
        entry = {
            'id': str(m.get('id') or ''),
            'category': cat,
            'tier': str(m.get('tier') or 'short_term'),
            'content': content[:300],
        }
        if cat in _LIFE_CATEGORIES:
            if len(life_memories) < 28:
                life_memories.append(entry)
        else:
            if len(work_memories) < 42:
                work_memories.append(entry)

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
        if page_type == 'person':
            continue
        if page_type not in {'methodology', 'project', 'entity'}:
            continue
        title = str(p.get('title') or '').strip()
        summary = str(p.get('summary') or '').strip()
        if not title or _contains_blacklisted(f'{title} {summary}', blacklist):
            continue
        key_facts = [
            str(x)[:160] for x in (p.get('key_facts') or [])[:6] if str(x).strip() and not _contains_blacklisted(str(x), blacklist)
        ]
        points = [
            str(x)[:160]
            for x in (p.get('methodology_points') or [])[:5]
            if str(x).strip() and not _contains_blacklisted(str(x), blacklist)
        ]
        raw_md = str(p.get('content_md') or '').strip()
        excerpt = ''
        if raw_md and not _contains_blacklisted(raw_md[:600], blacklist):
            excerpt = raw_md[:600]
        wiki_out.append(
            {
                'id': str(p.get('id') or ''),
                'page_type': page_type,
                'title': title[:80],
                'summary': summary[:320],
                'source_count': int(p.get('source_count') or 0),
                'key_facts': key_facts,
                'points': points,
                'excerpt': excerpt,
            }
        )

    summaries_out: list[dict[str, Any]] = []
    try:
        raw_summaries = daily_summaries_db.get_daily_summaries(uid, limit=20)
    except Exception:
        logger.exception('ip_card: failed to read daily summaries')
        raw_summaries = []
    for s in raw_summaries or []:
        if not isinstance(s, dict):
            continue
        headline = str(s.get('headline') or '').strip()
        overview = str(s.get('overview') or '').strip()
        if not headline and not overview:
            continue
        if _contains_blacklisted(f'{headline} {overview}', blacklist):
            continue
        raw_insights = s.get('insights') if isinstance(s.get('insights'), list) else []
        insights = [
            str(i)[:160] for i in raw_insights[:4] if isinstance(i, str) and i.strip() and not _contains_blacklisted(i, blacklist)
        ]
        raw_hl = s.get('highlights') if isinstance(s.get('highlights'), list) else []
        hl_texts = []
        for h in raw_hl[:4]:
            txt = h.get('topic') or h.get('summary') or '' if isinstance(h, dict) else str(h)
            txt = str(txt).strip()
            if txt and not _contains_blacklisted(txt, blacklist):
                hl_texts.append(txt[:160])
        summaries_out.append(
            {
                'date': str(s.get('date') or '')[:10],
                'headline': headline[:120],
                'overview': overview[:300],
                'highlights': hl_texts,
                'insights': insights,
            }
        )

    highlights_out: list[dict[str, Any]] = []
    activities_out: list[dict[str, Any]] = []
    recent_topics_out: list[dict[str, Any]] = []
    since = datetime.now(timezone.utc) - timedelta(days=120)
    try:
        raw_convos = conversations_db.get_conversations_without_photos(
            uid,
            limit=80,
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
        raw_score = structured.get('usefulness_score')
        score = int(raw_score) if str(raw_score or '').isdigit() else 0
        date_str = _format_date(conv.get('started_at') or conv.get('created_at'))

        if quote and social_worthy is not False and not is_meta_summary_text(quote):
            if not _contains_blacklisted(f'{quote} {reason}', blacklist):
                highlights_out.append(
                    {
                        'id': conv_id,
                        'quote': quote[:240],
                        'note': reason[:180],
                        'context_title': title[:80],
                        'angle': angle,
                        'score': score,
                        'date': date_str,
                    }
                )

        if title and overview and not _contains_blacklisted(f'{title} {overview}', blacklist):
            if len(recent_topics_out) < 20:
                recent_topics_out.append({'date': date_str, 'title': title[:80], 'overview': overview[:200]})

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
                    'overview': overview[:220],
                    'date': date_str,
                    'city': city,
                }
            )

    goals_out: list[dict[str, Any]] = []
    try:
        raw_goals = goals_db.get_user_goals(uid, limit=8)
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
        'work_memories': work_memories,
        'life_memories': life_memories,
        'wiki': wiki_out[:22],
        'daily_summaries': summaries_out[:14],
        'highlights': highlights_out[:20],
        'recent_conversations': recent_topics_out[:16],
        'activities': activities_out[:12],
        'goals': goals_out[:6],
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


def _build_stage1_prompt(evidence: dict[str, list[dict[str, Any]]], display_name: str) -> str:
    return (
        '你是《人物》杂志主编兼顶级个人品牌策展人，对标 peng-shan.com 的叙事质感与信息密度。\n'
        '请严格基于以下真实素材，为用户撰写一份【立体、真实、有锋芒、有人味】的个人 IP 名片 JSON。\n\n'
        '=== 铁律（违反任何一条即为失败）===\n'
        '1. 【严禁风格标签前缀】任何字段内禁止出现“专业克制版：”“创作者锋芒版：”“轻松社交版：”等前缀！直接写正文。\n'
        '2. 【严禁把微观执行工单/SOP写成特长或经历】禁止出现“电商上架核验”“社媒数据验收”“接口排查”“表单检查”“会议纪要整理”这类实习生级核对清单。\n'
        '   如果素材里只有偏细碎的操作，必须向上抽象 1–2 个层级为真正的高维能力（如“AI 硬件商业化闭环”“内容增长实验体系”），或者直接舍弃噪音。\n'
        '3. 【严禁把模糊目标硬凑成经历】像“把 App 做好”“继续推进项目”是目标，不能写成一条经历。experiences 必须是有真实脉络的项目/职业阶段，\n'
        '   每条必须提炼 highlight_result（最核心的突破/结果或具体里程碑，绝不编造数字）。\n'
        '4. 【严禁跨区块车轱辘话重复】\n'
        '   - identity.bio_paragraphs：用 2–3 段第一人称（“我…”）写人物主线：从哪来 → 做了什么关键转型 → 为什么现在在做这件事。\n'
        '   - opinions（核心观点，放在履历前面！）：写 3–5 个不同维度的深度认知，每条必须包含：\n'
        '     topic_tag（2–6字小主题）+ headline（一针见血的破题标题）+ quote（核心判断金句）+ example（用素材里的真实经历/场景具体展开，1–3句，杜绝空洞鸡汤）。\n'
        '   - specialties：3–4 个高维能力，每个给出具体方法或场景证明。\n'
        '   - beyond_work（写在履历之外）：从 life_memories、daily_summaries 和对话里提炼性格底色！\n'
        '     包含 persona_tags（3–5 个标签）、motto（一句有态度的生活宣言）、value_order（3–5 个价值观排序，含 name 与 keywords）、traits（2–4 个真实生活/处事切片）。\n'
        '5. 【key_metrics（3 个权威锚点数字）】只允许提取素材中有明确依据的真实数字（年限、人数、项目数、增长率、距离等）；\n'
        '   若素材中不足 3 个真实数字，宁可少给（1–2 个或空数组），严禁杜撰！\n'
        '6. 【脱敏与零纪要味】泛化第三方人名、未公开公司/客户名及保密报价；严禁“录音中提到”“讨论了”“会议复盘”等口吻。\n'
        '7. 语言跟随素材主语言（中文为主时全部使用简体中文）。\n'
        '8. 仅返回合法 JSON 对象，结构如下：\n'
        '{\n'
        '  "identity": {\n'
        '    "domain_kicker": "AI HARDWARE · PERSONAL MEMORY",\n'
        '    "role_headline": "一句话身份与核心背书（不超过36字）",\n'
        '    "tagline_candidates": ["直接写定位正文1", "直接写定位正文2", "直接写定位正文3"],\n'
        '    "bio_paragraphs": ["第一段：背景与路径…", "第二段：当下聚焦与理念…"],\n'
        '    "key_metrics": [{"value": "10+", "label": "标签", "context": "口径说明"}],\n'
        '    "city": "", "now_focus": "", "looking_for": ""\n'
        '  },\n'
        '  "specialties": [{"title": "高维能力名", "proof": "方法与真实场景证明", "source_id": ""}],\n'
        '  "experiences": [{"title": "项目/经历", "role": "", "period": "", "highlight_result": "核心结果/里程碑", "summary": "做了什么与关键判断", "status": "ongoing|past", "source_id": ""}],\n'
        '  "opinions": [{"topic_tag": "主题", "headline": "破题标题", "quote": "锋利核心判断", "example": "结合真实经历的具体例证", "note": "一句补充", "angle": "counter_intuitive|case_study|pain_point|playbook|emotion_story|insight", "source_id": ""}],\n'
        '  "activities": [{"name": "活动名", "date": "YYYY-MM-DD", "city": "", "organizer": "", "role": "参与者|分享者|组织者", "takeaway": "", "source_id": ""}],\n'
        '  "beyond_work": {\n'
        '    "persona_tags": ["标签1", "标签2", "标签3"],\n'
        '    "motto": "有态度的生活宣言",\n'
        '    "value_order": [{"name": "自由", "keywords": "时间 · 空间 · 选择权"}],\n'
        '    "traits": [{"title": "短标题", "detail": "真实处事/生活切片"}]\n'
        '  },\n'
        '  "topics": {"open_to_talk": ["..."], "can_help": ["..."], "not_interested": ["..."]}\n'
        '}\n'
        f'用户昵称：{display_name or "（未提供，请保持空或用第一人称）"}\n'
        f'素材：\n{json.dumps(evidence, ensure_ascii=False)}'
    )


def _build_stage2_polish_prompt(draft_json: dict[str, Any]) -> str:
    return (
        '你是一位极其挑剔的杂志总编，请审核并重写润色这份个人 IP 名片初稿 JSON，让它达到 peng-shan.com 的发布水准：\n'
        '1. 检查并删除或升维所有听起来像实习生 SOP / 日常核对工单的条目（如“XX核验”“XX验收”“测试记录”）。\n'
        '2. 检查并删除所有“专业克制版：”“创作者版：”等标签前缀。\n'
        '3. 消除跨区块重复表达：确保 NOW、About、Specialties、Experiences 各司其职，不重复同一句话。\n'
        '4. 检查 opinions：每条必须观点鲜明、headline 像杂志标题、example 具体有画面感；删掉空洞废话。\n'
        '5. 检查 beyond_work：确保真实、松弛、有人味，不像简历套话。\n'
        '6. 严禁新增初稿/原意里没有的虚假数字、公司名或头衔。\n'
        '7. 保持完全相同的 JSON 字段结构，仅返回润色后的合法 JSON 对象。\n'
        f'初稿 JSON：\n{json.dumps(draft_json, ensure_ascii=False)}'
    )


def _sanitize_editorial_payload(payload: dict[str, Any]) -> dict[str, Any]:
    """Deterministically strip leaked prefixes and trim empty/boilerplate strings."""
    out = dict(payload)
    ident = dict(out.get('identity') or {}) if isinstance(out.get('identity'), dict) else {}
    if ident.get('tagline_candidates') and isinstance(ident['tagline_candidates'], list):
        cleaned_cands: list[str] = []
        seen: set[str] = set()
        for c in ident['tagline_candidates']:
            if not isinstance(c, str):
                continue
            val = _strip_style_prefix(c)
            key = _norm_key(val)
            if val and key not in seen:
                seen.add(key)
                cleaned_cands.append(val[:160])
        ident['tagline_candidates'] = cleaned_cands[:3]
    for k in ('domain_kicker', 'role_headline', 'now_focus', 'looking_for', 'city'):
        if isinstance(ident.get(k), str):
            ident[k] = _strip_style_prefix(ident[k])
    if isinstance(ident.get('bio_paragraphs'), list):
        ident['bio_paragraphs'] = [
            _strip_style_prefix(str(p))[:400] for p in ident['bio_paragraphs'] if str(p).strip()
        ][:3]
    out['identity'] = ident

    for section, text_keys in (
        ('specialties', ('title', 'proof')),
        ('experiences', ('title', 'role', 'period', 'highlight_result', 'summary')),
        ('opinions', ('topic_tag', 'headline', 'quote', 'note', 'example')),
        ('activities', ('name', 'city', 'organizer', 'role', 'takeaway')),
    ):
        rows = out.get(section)
        if not isinstance(rows, list):
            continue
        cleaned_rows = []
        for row in rows:
            if not isinstance(row, dict):
                continue
            row_copy = dict(row)
            for tk in text_keys:
                if isinstance(row_copy.get(tk), str):
                    row_copy[tk] = _strip_style_prefix(row_copy[tk])
            cleaned_rows.append(row_copy)
        out[section] = cleaned_rows

    if isinstance(out.get('beyond_work'), dict):
        bw = dict(out['beyond_work'])
        if isinstance(bw.get('motto'), str):
            bw['motto'] = _strip_style_prefix(bw['motto'])[:120]
        out['beyond_work'] = bw
    return out


def _deterministic_fallback_payload(evidence: dict[str, list[dict[str, Any]]], display_name: str) -> dict[str, Any]:
    methodologies = [p for p in evidence['wiki'] if p.get('page_type') == 'methodology']
    projects = [p for p in evidence['wiki'] if p.get('page_type') in {'project', 'entity'}]

    specialties = [
        {
            'title': str(p['title'])[:40],
            'proof': str(p['summary'] or (p['points'][0] if p.get('points') else ''))[:180],
            'source_id': str(p.get('id') or ''),
        }
        for p in methodologies[:4]
    ]
    if not specialties:
        for m in evidence['work_memories'][:4]:
            specialties.append({'title': m['content'][:20], 'proof': m['content'][:140], 'source_id': m['id']})

    experiences = [
        {
            'title': str(p['title'])[:60],
            'role': '',
            'period': '',
            'highlight_result': str(p['key_facts'][0])[:120] if p.get('key_facts') else '',
            'summary': str(p['summary'])[:220],
            'status': 'ongoing',
            'source_id': str(p.get('id') or ''),
        }
        for p in projects[:4]
    ]

    opinions = [
        {
            'topic_tag': str(h.get('context_title') or '观点')[:8],
            'headline': str(h['quote'])[:42],
            'quote': str(h['quote'])[:160],
            'example': str(h.get('note') or '')[:220],
            'note': '',
            'angle': h.get('angle') if h.get('angle') in _VALID_ANGLES else 'insight',
            'source_id': str(h.get('id') or ''),
        }
        for h in evidence['highlights'][:4]
    ]

    activities = [
        {
            'name': str(a['title'])[:80],
            'date': str(a.get('date') or ''),
            'city': str(a.get('city') or ''),
            'organizer': '',
            'role': '参与者',
            'takeaway': str(a.get('overview') or '')[:140],
            'source_id': str(a.get('id') or ''),
        }
        for a in evidence['activities'][:4]
    ]

    life_traits = [
        {'title': str(m['content'])[:18], 'detail': str(m['content'])[:120]}
        for m in evidence['life_memories'][:3]
    ]

    now_focus = str(evidence['goals'][0]['title'])[:120] if evidence['goals'] else ''
    top_topics = [s['title'] for s in specialties[:3]] + [e['title'] for e in experiences[:2]]
    bio = [s['overview'] for s in evidence['daily_summaries'][:2] if s.get('overview')]
    return {
        'identity': {
            'domain_kicker': 'LIVING IDENTITY',
            'role_headline': display_name or '',
            'tagline_candidates': [
                f'聚焦 {top_topics[0]}，把真实经历沉淀成长期判断' if top_topics else '持续记录与创造的实践者',
                '用真实对话与作品建立连接',
                '欢迎聊产品、内容与有趣的线下探索',
            ],
            'bio_paragraphs': bio[:2],
            'key_metrics': [],
            'city': '',
            'now_focus': now_focus,
            'looking_for': '',
        },
        'specialties': specialties,
        'experiences': experiences,
        'opinions': opinions,
        'activities': activities,
        'beyond_work': {
            'persona_tags': [],
            'motto': '',
            'value_order': [],
            'traits': life_traits,
        },
        'topics': {
            'open_to_talk': top_topics[:5],
            'can_help': [s['title'] for s in specialties[:3]],
            'not_interested': [],
        },
    }


def _invoke_compiler_llm(uid: str, evidence: dict[str, list[dict[str, Any]]], display_name: str) -> dict[str, Any]:
    stage1_prompt = _build_stage1_prompt(evidence, display_name)
    try:
        with track_usage(uid, Features.PERSONA):
            llm = get_llm('knowledge_graph')
            stage1_resp = llm.invoke(stage1_prompt)
        stage1_json = _parse_json_object(getattr(stage1_resp, 'content', stage1_resp))
    except Exception:
        logger.warning('ip_card compiler stage1 LLM failed; using deterministic fallback', exc_info=True)
        return _sanitize_editorial_payload(_deterministic_fallback_payload(evidence, display_name))

    try:
        stage2_prompt = _build_stage2_polish_prompt(stage1_json)
        with track_usage(uid, Features.PERSONA):
            stage2_resp = get_llm('knowledge_graph').invoke(stage2_prompt)
        polished = _parse_json_object(getattr(stage2_resp, 'content', stage2_resp))
        return _sanitize_editorial_payload(polished)
    except Exception:
        logger.warning('ip_card compiler stage2 polish failed; keeping stage1 draft', exc_info=True)
        return _sanitize_editorial_payload(stage1_json)


def _norm_key(text: str) -> str:
    return re.sub(r'\s+', '', (text or '').strip().casefold())


def _build_items(
    payload: dict[str, Any],
) -> tuple[list[SpecialtyItem], list[ExperienceItem], list[OpinionItem], list[ActivityItem]]:
    specialties: list[SpecialtyItem] = []
    for raw in (payload.get('specialties') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        title = _strip_style_prefix(str(raw.get('title') or ''))
        if not title:
            continue
        src = str(raw.get('source_id') or '').strip()
        specialties.append(
            SpecialtyItem(
                title=title[:80],
                proof=_strip_style_prefix(str(raw.get('proof') or ''))[:240],
                source_refs=[{'id': src}] if src else [],
            )
        )

    experiences: list[ExperienceItem] = []
    for raw in (payload.get('experiences') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        title = _strip_style_prefix(str(raw.get('title') or ''))
        if not title:
            continue
        status_raw = str(raw.get('status') or 'ongoing').strip().lower()
        status = 'past' if status_raw == 'past' else 'ongoing'
        src = str(raw.get('source_id') or '').strip()
        experiences.append(
            ExperienceItem(
                title=title[:100],
                role=_strip_style_prefix(str(raw.get('role') or ''))[:80],
                period=_strip_style_prefix(str(raw.get('period') or ''))[:60],
                highlight_result=_strip_style_prefix(str(raw.get('highlight_result') or ''))[:180],
                summary=_strip_style_prefix(str(raw.get('summary') or ''))[:360],
                status=status,
                source_refs=[{'id': src}] if src else [],
            )
        )

    opinions: list[OpinionItem] = []
    for raw in (payload.get('opinions') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        headline = _strip_style_prefix(str(raw.get('headline') or ''))
        quote = _strip_style_prefix(str(raw.get('quote') or ''))
        if not quote and not headline:
            continue
        angle_raw = str(raw.get('angle') or 'insight').strip()
        angle: OpinionAngle = angle_raw if angle_raw in _VALID_ANGLES else 'insight'  # type: ignore[assignment]
        src = str(raw.get('source_id') or '').strip()
        opinions.append(
            OpinionItem(
                topic_tag=_strip_style_prefix(str(raw.get('topic_tag') or ''))[:32],
                headline=headline[:120],
                quote=(quote or headline)[:280],
                note=_strip_style_prefix(str(raw.get('note') or ''))[:240],
                example=_strip_style_prefix(str(raw.get('example') or ''))[:420],
                angle=angle,
                source_refs=[{'id': src}] if src else [],
            )
        )

    activities: list[ActivityItem] = []
    for raw in (payload.get('activities') or [])[:6]:
        if not isinstance(raw, dict):
            continue
        name = _strip_style_prefix(str(raw.get('name') or ''))
        if not name:
            continue
        src = str(raw.get('source_id') or '').strip()
        activities.append(
            ActivityItem(
                name=name[:120],
                date=str(raw.get('date') or '').strip()[:40],
                city=_strip_style_prefix(str(raw.get('city') or ''))[:60],
                organizer=_strip_style_prefix(str(raw.get('organizer') or ''))[:80],
                role=_strip_style_prefix(str(raw.get('role') or '参与者'))[:40] or '参与者',
                takeaway=_strip_style_prefix(str(raw.get('takeaway') or ''))[:240],
                verified=False,
                source_refs=[{'id': src}] if src else [],
            )
        )

    return specialties, experiences, opinions, activities


def _build_key_metrics(raw_metrics: Any) -> list[KeyMetricItem]:
    if not isinstance(raw_metrics, list):
        return []
    out: list[KeyMetricItem] = []
    for raw in raw_metrics[:3]:
        if not isinstance(raw, dict):
            continue
        value = str(raw.get('value') or '').strip()[:32]
        label = str(raw.get('label') or '').strip()[:40]
        if not value or not label:
            continue
        out.append(
            KeyMetricItem(
                value=value,
                label=label,
                context=str(raw.get('context') or '').strip()[:100],
            )
        )
    return out


def _build_beyond_work(raw_bw: Any, *, existing: BeyondWorkBlock) -> BeyondWorkBlock:
    if existing.locked_by_user:
        return existing
    if not isinstance(raw_bw, dict):
        return existing
    persona_tags = [
        _strip_style_prefix(str(t))[:24] for t in (raw_bw.get('persona_tags') or []) if str(t).strip()
    ][:6]
    motto = _strip_style_prefix(str(raw_bw.get('motto') or ''))[:120]
    value_order = [
        ValueOrderItem(
            name=_strip_style_prefix(str(v.get('name') or ''))[:24],
            keywords=_strip_style_prefix(str(v.get('keywords') or ''))[:80],
        )
        for v in (raw_bw.get('value_order') or [])[:6]
        if isinstance(v, dict) and str(v.get('name') or '').strip()
    ]
    traits = [
        LifeTraitItem(
            title=_strip_style_prefix(str(tr.get('title') or ''))[:60],
            detail=_strip_style_prefix(str(tr.get('detail') or ''))[:240],
        )
        for tr in (raw_bw.get('traits') or [])[:6]
        if isinstance(tr, dict) and str(tr.get('title') or '').strip()
    ]
    return BeyondWorkBlock(
        persona_tags=persona_tags,
        motto=motto,
        value_order=value_order,
        traits=traits,
        visibility=existing.visibility,
        locked_by_user=False,
    )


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
        (s.target_block, _norm_key(str(s.item.get('title') or s.item.get('headline') or s.item.get('quote') or s.item.get('name') or '')))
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
                    reason='从你的 Wiki 与长期记忆中提炼出新能力',
                )
            )
            seen_sug.add(('specialties', k))

    ops_keys = {_norm_key(i.headline or i.quote) for i in draft.opinions}
    for item in gen_ops:
        k = _norm_key(item.headline or item.quote)
        if k and k not in ops_keys and ('opinions', k) not in seen_sug:
            additions.append(
                InboxSuggestion(
                    target_block='opinions',
                    item=item.model_dump(mode='json'),
                    reason='从近期高分表达与每日总结中提炼出新观点',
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
                    reason='从你的项目页中发现新代表经历',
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
    mode: Literal['initial', 'refresh', 'regenerate'] = 'initial',
    display_name_hint: str = '',
    firestore_client: Any = None,
) -> IpCardDraft:
    """Compile, regenerate, or incrementally refresh the user's encrypted IP card draft."""
    existing = ip_card_db.get_draft(uid, firestore_client=firestore_client)
    draft = existing or IpCardDraft(
        handle=ip_card_db.suggest_default_handle(uid, display_name_hint),
        identity=IdentityBlock(display_name=display_name_hint),
    )
    if not draft.handle:
        draft = draft.model_copy(
            update={'handle': ip_card_db.suggest_default_handle(uid, draft.identity.display_name or display_name_hint)}
        )

    effective_name = (display_name_hint or '').strip() or draft.identity.display_name
    evidence = _collect_filtered_evidence(uid, draft.never_mention)
    if not any(evidence.values()):
        raise ValueError('no_ip_card_evidence')

    payload = _invoke_compiler_llm(uid, evidence, effective_name)
    gen_specs, gen_exps, gen_ops, gen_acts = _build_items(payload)

    now_iso = utc_now_iso()
    if mode == 'refresh' and existing is not None:
        new_inbox = _append_inbox_suggestions(draft, gen_specs, gen_exps, gen_ops, gen_acts)
        updated = draft.model_copy(
            update={
                'inbox_suggestions': new_inbox,
                'last_compiled_at': now_iso,
            }
        )
    else:
        overwrite = mode == 'regenerate'
        raw_ident = payload.get('identity') if isinstance(payload.get('identity'), dict) else {}
        candidates = [
            _strip_style_prefix(str(c))[:160]
            for c in (raw_ident.get('tagline_candidates') or [])
            if isinstance(c, str) and _strip_style_prefix(str(c))
        ][:3]
        gen_bio = [
            _strip_style_prefix(str(p))[:400]
            for p in (raw_ident.get('bio_paragraphs') or [])
            if isinstance(p, str) and _strip_style_prefix(str(p))
        ][:3]
        gen_metrics = _build_key_metrics(raw_ident.get('key_metrics'))

        ident = draft.identity
        new_tagline = (candidates[0] if (overwrite or not ident.tagline) and candidates else ident.tagline)
        new_ident = ident.model_copy(
            update={
                'display_name': ident.display_name or effective_name,
                'domain_kicker': (
                    _strip_style_prefix(str(raw_ident.get('domain_kicker') or ''))[:80]
                    if (overwrite or not ident.domain_kicker)
                    else ident.domain_kicker
                ),
                'role_headline': (
                    _strip_style_prefix(str(raw_ident.get('role_headline') or ''))[:140]
                    if (overwrite or not ident.role_headline)
                    else ident.role_headline
                ),
                'tagline': new_tagline,
                'tagline_candidates': candidates or ident.tagline_candidates,
                'bio_paragraphs': gen_bio if (overwrite or not ident.bio_paragraphs) and gen_bio else ident.bio_paragraphs,
                'key_metrics': _merge_keeping_locked(ident.key_metrics, gen_metrics, lambda m: f'{m.value}:{m.label}'),
                'city': (
                    _strip_style_prefix(str(raw_ident.get('city') or ''))[:80]
                    if (overwrite or not ident.city)
                    else ident.city
                ),
                'now_focus': (
                    _strip_style_prefix(str(raw_ident.get('now_focus') or ''))[:240]
                    if (overwrite or not ident.now_focus)
                    else ident.now_focus
                ),
                'looking_for': (
                    _strip_style_prefix(str(raw_ident.get('looking_for') or ''))[:240]
                    if (overwrite or not ident.looking_for)
                    else ident.looking_for
                ),
            }
        )

        new_beyond = _build_beyond_work(payload.get('beyond_work'), existing=draft.beyond_work)

        raw_topics = payload.get('topics') if isinstance(payload.get('topics'), dict) else {}
        if draft.topics.locked_by_user:
            new_topics = draft.topics
        else:
            new_topics = TopicsBlock(
                open_to_talk=[_strip_style_prefix(str(x))[:40] for x in (raw_topics.get('open_to_talk') or []) if str(x).strip()][:8],
                can_help=[_strip_style_prefix(str(x))[:40] for x in (raw_topics.get('can_help') or []) if str(x).strip()][:8],
                not_interested=[
                    _strip_style_prefix(str(x))[:40] for x in (raw_topics.get('not_interested') or []) if str(x).strip()
                ][:6],
                visibility=draft.topics.visibility,
                locked_by_user=False,
            )

        updated = draft.model_copy(
            update={
                'identity': new_ident,
                'specialties': _merge_keeping_locked(draft.specialties, gen_specs, lambda i: i.title),
                'experiences': _merge_keeping_locked(draft.experiences, gen_exps, lambda i: i.title),
                'opinions': _merge_keeping_locked(draft.opinions, gen_ops, lambda i: i.headline or i.quote),
                'activities': _merge_keeping_locked(draft.activities, gen_acts, lambda i: i.name),
                'beyond_work': new_beyond,
                'topics': new_topics,
                'last_compiled_at': now_iso,
            }
        )

    _violations, risk_map = scan_card_privacy(updated)
    updated = apply_risk_flags(updated, risk_map)
    return ip_card_db.save_draft(uid, updated, firestore_client=firestore_client)

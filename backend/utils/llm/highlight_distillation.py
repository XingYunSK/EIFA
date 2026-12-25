"""Batch AI distillation for social-media-publishable daily highlights."""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
from typing import Any, Dict, List, Literal, Mapping, Optional, Sequence

from cachetools import TTLCache
from pydantic import BaseModel, Field

from utils.llm.clients import get_llm
from utils.observability.fallback import record_fallback

logger = logging.getLogger(__name__)

HIGHLIGHT_DISTILL_PROMPT_VERSION = 'hl-distill-v2-social'
_DISTILL_CACHE: TTLCache = TTLCache(maxsize=512, ttl=21600)
_MAX_SEGMENTS_PER_CONV = 28
_MAX_CHARS_PER_SEGMENT = 260
_MAX_BATCH_SIZE = 10

_META_SUMMARY_PREFIX_RE = re.compile(
    r'^\s*(?:'
    r'讨论了|讨论一种|本次对话|这段录音|本段对话|会议讨论|会议复盘|对话中提到|对话提及|录音中提到|录音提到|'
    r'材料指出|内容围绕|主要讨论|主要围绕|重点讨论|沟通了|'
    r'认证工作仍在进行[；;]|'
    r'(?:the\s+)?(?:conversation|meeting|recording|call)\s+(?:discussed|covered|focused|mentioned|talked)|'
    r'(?:discussed|talked\s+about|reviewed|covered|mentioned)\s+'
    r')',
    re.IGNORECASE,
)

_META_SUMMARY_INLINE_RE = re.compile(
    r'(?:对话提及|录音中提到|录音提到|讨论中认为|讨论了午饭|讨论了午餐|会议复盘了|本次对话主要|'
    r'应纳入排期|优先追齐|明确了.*方向|补交.*图纸)',
    re.IGNORECASE,
)

_RAW_MARKDOWN_BULLET_RE = re.compile(r'(?:^|\n)\s*[-*+]\s+')

_CJK_RE = re.compile(r'[\u4e00-\u9fff]')

SocialAngle = Literal['counter_intuitive', 'case_study', 'pain_point', 'playbook', 'emotion_story']
SuggestedFormat = Literal['xiaohongshu', 'spoken', 'quote', 'journal']
_VALID_SOCIAL_ANGLES = frozenset({'counter_intuitive', 'case_study', 'pain_point', 'playbook', 'emotion_story'})
_VALID_SUGGESTED_FORMATS = frozenset({'xiaohongshu', 'spoken', 'quote', 'journal'})


class DistilledHighlight(BaseModel):
    """Structured AI-distilled highlight optimized for social-media publishing."""

    conversation_id: str
    highlight_quote: str
    highlight_reason: str
    highlight_segment_ids: List[str] = Field(default_factory=list)
    social_angle: SocialAngle = 'playbook'
    suggested_format: SuggestedFormat = 'xiaohongshu'
    social_worthy: bool = True
    usefulness_score: int = Field(default=3, ge=1, le=5)


def is_meta_summary_text(text: str) -> bool:
    """Return True if [text] relies on dry 3rd-person reporting or internal-memo wrappers."""
    cleaned = (text or '').strip()
    if not cleaned:
        return False
    return bool(_META_SUMMARY_PREFIX_RE.search(cleaned) or _META_SUMMARY_INLINE_RE.search(cleaned))


def needs_highlight_distillation(
    conv: Mapping[str, Any],
    quote: Optional[str] = None,
    reason: Optional[str] = None,
) -> bool:
    """Return True when a highlight lacks sharp, social-ready creator copy."""
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    explicit_quote = str(structured.get('highlight_quote') or '').strip()
    explicit_reason = str(structured.get('highlight_reason') or '').strip()
    effective_quote = (quote if quote is not None else explicit_quote).strip()
    effective_reason = (reason if reason is not None else explicit_reason).strip()

    if not explicit_quote:
        return True
    if not effective_quote or is_meta_summary_text(effective_quote):
        return True
    if _RAW_MARKDOWN_BULLET_RE.search(effective_quote):
        return True
    if len(effective_quote) > 60 and _CJK_RE.search(effective_quote):
        return True
    if not effective_reason:
        return True
    # Raw ASR text copied into reason instead of a concise creator angle.
    segment_texts = {
        str(seg.get('text') or '').strip()
        for seg in (conv.get('transcript_segments') or [])
        if isinstance(seg, Mapping) and str(seg.get('text') or '').strip()
    }
    if effective_reason in segment_texts:
        return True
    if is_meta_summary_text(effective_reason):
        return True
    return False


def _detect_language(conversations: Sequence[Mapping[str, Any]]) -> str:
    sample_parts: List[str] = []
    for conv in conversations:
        structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
        sample_parts.append(str(structured.get('title') or ''))
        sample_parts.append(str(structured.get('overview') or ''))
        for seg in (conv.get('transcript_segments') or [])[:5]:
            if isinstance(seg, Mapping):
                sample_parts.append(str(seg.get('text') or ''))
    sample = ' '.join(sample_parts)
    cjk_count = len(_CJK_RE.findall(sample))
    return 'zh-CN' if cjk_count >= 10 else 'en'


def _valid_segment_map(conv: Mapping[str, Any]) -> Dict[str, Dict[str, Any]]:
    result: Dict[str, Dict[str, Any]] = {}
    for seg in conv.get('transcript_segments') or []:
        if not isinstance(seg, Mapping):
            continue
        seg_id = str(seg.get('id') or '').strip()
        text = str(seg.get('text') or '').strip()
        if seg_id and text:
            result[seg_id] = {'id': seg_id, 'text': text}
    return result


def _content_fingerprint(conv: Mapping[str, Any]) -> str:
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    payload = json.dumps(
        {
            'title': str(structured.get('title') or ''),
            'overview': str(structured.get('overview') or '')[:400],
            'seg_count': len(conv.get('transcript_segments') or []),
            'first_seg': (
                str((conv.get('transcript_segments') or [{}])[0].get('text') or '')[:120]
                if (conv.get('transcript_segments') or [])
                and isinstance((conv.get('transcript_segments') or [{}])[0], Mapping)
                else ''
            ),
            'last_seg': (
                str((conv.get('transcript_segments') or [{}])[-1].get('text') or '')[:120]
                if (conv.get('transcript_segments') or [])
                and isinstance((conv.get('transcript_segments') or [{}])[-1], Mapping)
                else ''
            ),
        },
        ensure_ascii=False,
        sort_keys=True,
    )
    return hashlib.sha256(payload.encode('utf-8')).hexdigest()[:16]


def _format_conv_for_prompt(conv: Mapping[str, Any]) -> Dict[str, Any]:
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    segments = [
        seg
        for seg in (conv.get('transcript_segments') or [])
        if isinstance(seg, Mapping) and str(seg.get('id') or '').strip() and str(seg.get('text') or '').strip()
    ]
    if len(segments) > _MAX_SEGMENTS_PER_CONV:
        head = segments[:10]
        tail = segments[-18:]
        selected_segs = head + tail
    else:
        selected_segs = segments

    transcript_lines = [
        f"[{str(seg.get('id')).strip()}] {str(seg.get('text')).strip()[:_MAX_CHARS_PER_SEGMENT]}"
        for seg in selected_segs
    ]
    sections_brief: List[str] = []
    for sec in (structured.get('sections') or [])[:4]:
        if not isinstance(sec, Mapping):
            continue
        heading = str(sec.get('heading') or '').strip()
        body = ' '.join(str(sec.get('body_markdown') or '').split())[:220]
        if heading or body:
            sections_brief.append(f'{heading}: {body}' if heading and body else (heading or body))

    return {
        'conversation_id': str(conv.get('id') or ''),
        'title': str(structured.get('title') or '').strip(),
        'sections': sections_brief,
        'transcript': '\n'.join(transcript_lines),
    }


def _build_distill_prompt(convs_payload: List[Dict[str, Any]], *, language: str) -> str:
    if language == 'zh-CN':
        lang_rules = (
            '输出语言：简体中文。保留专有名词、英文缩写（如 FCC、CE、ISO9001）与真实数字。\n'
            '你的身份：顶级自媒体内容主编（擅长小红书图文、抖音/视频号 60s 口播、朋友圈/即刻金句卡片、情绪手记）。\n'
            '任务目标：从真实录音里挖掘「发到社媒能让陌生人停下来看、点赞、收藏或评论」的创作素材——不是写内部会议纪要！\n\n'
            '字段要求：\n'
            '- highlight_quote（18～48 个汉字）：直接写成可当「封面大标题 / 视频前3秒钩子 / 金句卡片正文」的一句话。'
            '要有画面感、口语张力、反常识或数据反差，保留原话里的真实金句与核心数字（如「卖百万抽5%，卖不出不拿钱」「留存28%拉到54%」）。\n'
            '- highlight_reason（18～46 个汉字）：写给创作者看的「发帖角度/脚本切法」——明确说出开头怎么钩人、拆解什么痛点或情绪、适合引发哪类人共鸣或评论'
            '（例：用「卖不出不拿钱」做反常识开头，拆解轻资产代运营如何隔离垫资风险，适合引发老板和操盘手讨论）。\n'
            '- social_angle：从以下选一：\n'
            '  * counter_intuitive（反常识观点/破局思路）\n'
            '  * case_study（真实数据反差/实战案例）\n'
            '  * pain_point（用户吐槽/踩坑避雷）\n'
            '  * playbook（可抄作业的方法论/模式拆解）\n'
            '  * emotion_story（真实情绪波动/人间观察）\n'
            '- suggested_format：从以下选一：\n'
            '  * xiaohongshu（小红书图文：适合清单、避坑、前后对比、模式拆解）\n'
            '  * spoken（60s 口播：适合反常识钩子、犀利观点、商业故事）\n'
            '  * quote（金句卡片：适合短促有力的洞察/态度原话）\n'
            '  * journal（情绪手记：适合真诚感悟、个人故事、情绪共鸣）\n\n'
            '自动脱敏与剔除内部杂事（极其重要）：\n'
            '- 严禁把「下周二前补交PCB图纸」「打车发票报销」「投影仪报修」「拉群对账」「应纳入排期」「优先追齐材料」等内部待办/行政琐事写进 highlight_quote 或 highlight_reason。\n'
            '- 如果一段工作录音背后有大众通用的行业踩坑/规律（例如「工厂有ISO9001不等于能出海发货，FCC/CE无线认证至少提前留4周」），就提炼那个可公开分享的行业经验，丢掉内部催办细节！\n'
            '- 如果整段对话纯属内部行政/报销/设备报修/点外卖寒暄，完全没有值得公开发社媒的观点、踩坑、数据反差或故事，务必设 `social_worthy: false` 且 `usefulness_score: 1` 或 `2`！\n'
            '- 严禁第三人称汇报腔或空洞评价（「讨论了…」「本次对话…」「会议复盘了…」「录音提到…」「对话提及…」「这直接指出了…」「明确了…方向」）。\n'
        )
    else:
        lang_rules = (
            'Output language: English. Preserve proper nouns, acronyms, and exact numbers.\n'
            'Role: Top social-media content editor (Xiaohongshu, short-form spoken video, X threads, quote cards, journals).\n'
            'Goal: Mine real conversations for PUBLICLY PUBLISHABLE hooks, contrarian views, real data contrasts, '
            'relatable pain points, or authentic stories that make strangers stop scrolling, save, or comment — NOT internal meeting minutes.\n\n'
            'Field specs:\n'
            '- highlight_quote (10–24 words): Punchy cover headline / 3-second hook / quote-card line with vivid spoken energy and exact numbers/contrasts.\n'
            '- highlight_reason (10–24 words): Concrete creator angle stating the hook + story structure + who will resonate/comment.\n'
            '- social_angle: one of "counter_intuitive", "case_study", "pain_point", "playbook", "emotion_story".\n'
            '- suggested_format: one of "xiaohongshu", "spoken", "quote", "journal".\n'
            'Desensitize & filter internal admin:\n'
            '- Drop private tasks/chores (submitting CAD files by Tuesday, taxi receipts, projector repair, lunch orders). '
            'Extract only the publicly reusable lesson; if NONE exists, set `social_worthy: false` and `usefulness_score: 1` or `2`.\n'
            '- Strictly forbid third-person meta wrappers ("Discussed...", "This meeting covered...", "Explicitly aligned...").\n'
        )

    return (
        f'{lang_rules}\n'
        'STRICT GROUNDING & SCORING RULES:\n'
        '1. Strictly grounded in the transcript. NEVER invent numbers, percentages, deadlines, names, or outcomes not stated.\n'
        '   Respect exact distinctions (e.g., profit vs. revenue / 利润 vs 销售额, proposal vs. shipped).\n'
        '2. Keep BOTH sides of high-value contrasts when present (e.g., A/B 28%/6 vs 54%/31).\n'
        '3. `highlight_segment_ids`: copy ONLY exact `[segment-id]` keys that directly support `highlight_quote` (never invent IDs).\n'
        '4. `social_worthy`: boolean (`true` only if worth turning into public social media content; `false` for pure admin/logistics/small talk).\n'
        '5. `usefulness_score`: integer 1–5 rating SOCIAL PUBLISHABILITY & engagement potential '
        '(5 = viral-grade hook / sharp contrast / contrarian quote, 4 = strong relatable topic / pitfall / playbook, '
        '3 = usable with framing, 2 = weak / mostly internal, 1 = pure admin/receipts/chatter).\n\n'
        'Return ONLY a valid JSON object matching:\n'
        '{"highlights": [{"conversation_id": "...", "social_worthy": true, "highlight_quote": "...", '
        '"highlight_reason": "...", "highlight_segment_ids": ["..."], '
        '"social_angle": "counter_intuitive|case_study|pain_point|playbook|emotion_story", '
        '"suggested_format": "xiaohongshu|spoken|quote|journal", "usefulness_score": 5}]}\n\n'
        f'CONVERSATIONS:\n{json.dumps(convs_payload, ensure_ascii=False, indent=2)}'
    )


def _extract_json_object(raw_text: str) -> Dict[str, Any]:
    text = (raw_text or '').strip()
    if text.startswith('```'):
        text = text.split('\n', 1)[-1]
        if '```' in text:
            text = text.rsplit('```', 1)[0]
    start = text.find('{')
    end = text.rfind('}')
    if start < 0 or end <= start:
        raise ValueError('No JSON object found in highlight distillation response')
    parsed = json.loads(text[start : end + 1])
    if not isinstance(parsed, dict):
        raise ValueError('Expected JSON object from highlight distillation response')
    return parsed


def _has_configured_llm_credentials() -> bool:
    return bool(
        (os.environ.get('LLM_BINDING_HOST') and os.environ.get('LLM_BINDING_API_KEY'))
        or os.environ.get('OPENAI_API_KEY')
        or os.environ.get('ANTHROPIC_API_KEY')
        or os.environ.get('OMI_LLM_GATEWAY_URL')
    )


def distill_highlights_batch(
    conversations: Sequence[Mapping[str, Any]],
    *,
    llm: Any = None,
    timeout_seconds: float = 18.0,
    force_refresh: bool = False,
) -> Dict[str, DistilledHighlight]:
    """Distill social-media-publishable highlights in one batched LLM call.

    Fails open returning whatever cached items exist (or `{}`) when credentials are
    absent or the LLM call errors/times out.
    """
    results: Dict[str, DistilledHighlight] = {}
    to_distill: List[tuple[Mapping[str, Any], tuple[str, str, str]]] = []
    seen_ids: set[str] = set()

    for conv in conversations[:_MAX_BATCH_SIZE]:
        cid = str(conv.get('id') or '').strip()
        if not cid or cid in seen_ids:
            continue
        if not _valid_segment_map(conv):
            continue
        seen_ids.add(cid)
        cache_key = (cid, _content_fingerprint(conv), HIGHLIGHT_DISTILL_PROMPT_VERSION)
        if not force_refresh and cache_key in _DISTILL_CACHE:
            results[cid] = _DISTILL_CACHE[cache_key]
            continue
        to_distill.append((conv, cache_key))

    if not to_distill:
        return results

    if llm is None and not _has_configured_llm_credentials():
        return results

    try:
        active_llm = llm if llm is not None else get_llm('conv_structure', request_timeout=timeout_seconds)
        convs_only = [conv for conv, _key in to_distill]
        language = _detect_language(convs_only)
        payload = [_format_conv_for_prompt(conv) for conv in convs_only]
        prompt = _build_distill_prompt(payload, language=language)

        response = active_llm.invoke(prompt)
        content = getattr(response, 'content', response)
        if isinstance(content, list):
            content = ''.join(part.get('text', '') if isinstance(part, dict) else str(part) for part in content)
        parsed = _extract_json_object(str(content))
        raw_items = parsed.get('highlights')
        if not isinstance(raw_items, list):
            raise ValueError('highlight distillation response missing highlights list')

        by_id = {str(conv.get('id') or '').strip(): (conv, key) for conv, key in to_distill}
        for row in raw_items:
            if not isinstance(row, Mapping):
                continue
            cid = str(row.get('conversation_id') or '').strip()
            entry = by_id.get(cid)
            if entry is None:
                continue
            conv, cache_key = entry
            quote = ' '.join(str(row.get('highlight_quote') or '').split())[:280].strip()
            reason = ' '.join(str(row.get('highlight_reason') or '').split())[:200].strip()
            raw_social_worthy = row.get('social_worthy', True)
            social_worthy = bool(raw_social_worthy) if isinstance(raw_social_worthy, bool) else str(raw_social_worthy).strip().lower() not in ('false', '0', 'no')
            if not quote and social_worthy:
                continue
            if not reason and social_worthy:
                continue

            valid_segs = _valid_segment_map(conv)
            raw_seg_ids = row.get('highlight_segment_ids') or []
            if isinstance(raw_seg_ids, str):
                raw_seg_ids = [raw_seg_ids]
            seg_ids = (
                list(
                    dict.fromkeys(
                        sid.strip() for sid in raw_seg_ids if isinstance(sid, str) and sid.strip() in valid_segs
                    )
                )
                if isinstance(raw_seg_ids, list)
                else []
            )

            raw_angle = str(row.get('social_angle') or 'playbook').strip().lower()
            social_angle: SocialAngle = raw_angle if raw_angle in _VALID_SOCIAL_ANGLES else 'playbook'  # type: ignore[assignment]
            raw_format = str(row.get('suggested_format') or 'xiaohongshu').strip().lower()
            suggested_format: SuggestedFormat = raw_format if raw_format in _VALID_SUGGESTED_FORMATS else 'xiaohongshu'  # type: ignore[assignment]
            try:
                score_num = int(round(float(row.get('usefulness_score', 3))))
            except (TypeError, ValueError):
                score_num = 3
            usefulness_score = max(1, min(5, score_num))

            distilled = DistilledHighlight(
                conversation_id=cid,
                highlight_quote=quote,
                highlight_reason=reason,
                highlight_segment_ids=seg_ids,
                social_angle=social_angle,
                suggested_format=suggested_format,
                social_worthy=social_worthy and usefulness_score >= 3,
                usefulness_score=usefulness_score,
            )
            _DISTILL_CACHE[cache_key] = distilled
            results[cid] = distilled
    except Exception as exc:
        logger.warning('highlight_distillation: failed open error_type=%s', type(exc).__name__)
        record_fallback(
            component='daily_highlights',
            from_mode='llm_distillation',
            to_mode='heuristic_fallback',
            reason='distillation_error',
            outcome='degraded',
        )

    return results

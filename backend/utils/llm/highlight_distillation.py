"""Batch AI distillation for user-valuable daily highlights."""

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

HIGHLIGHT_DISTILL_PROMPT_VERSION = 'hl-distill-v1'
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
    r'(?:对话提及|录音中提到|录音提到|讨论中认为|讨论了午饭|讨论了午餐|会议复盘了|本次对话主要)',
    re.IGNORECASE,
)

_RAW_MARKDOWN_BULLET_RE = re.compile(r'(?:^|\n)\s*[-*+]\s+')

_CJK_RE = re.compile(r'[\u4e00-\u9fff]')

HighlightValueType = Literal['decision', 'insight', 'rule', 'risk', 'story']
_VALID_VALUE_TYPES = frozenset({'decision', 'insight', 'rule', 'risk', 'story'})


class DistilledHighlight(BaseModel):
    """Structured AI-distilled highlight optimized for mobile readability and user utility."""

    conversation_id: str
    highlight_quote: str
    highlight_reason: str
    highlight_segment_ids: List[str] = Field(default_factory=list)
    value_type: HighlightValueType = 'insight'
    usefulness_score: int = Field(default=3, ge=1, le=5)


def is_meta_summary_text(text: str) -> bool:
    """Return True if [text] starts with or relies on dry 3rd-person reporting wrappers."""
    cleaned = (text or '').strip()
    if not cleaned:
        return False
    return bool(_META_SUMMARY_PREFIX_RE.search(cleaned) or _META_SUMMARY_INLINE_RE.search(cleaned))


def needs_highlight_distillation(
    conv: Mapping[str, Any],
    quote: Optional[str] = None,
    reason: Optional[str] = None,
) -> bool:
    """Return True when a highlight lacks sharp, direct, user-helpful AI copy."""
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
    if len(effective_quote) > 68 and _CJK_RE.search(effective_quote):
        return True
    if not effective_reason:
        return True
    # Raw ASR text copied into reason instead of a concise usefulness note.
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
    # Keep first segments and end/substantive segments if very long.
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
            '输出语言：简体中文。保留专有名词、英文缩写（如 FCC、CE、ISO9001）与数字。\n'
            '长度要求：\n'
            '- highlight_quote：24～56 个汉字，像高管备忘录/卡片主标题一样直接给出核心结论、规则或带数据的反差，'
            '必须完整、顺口、一眼看懂，不能出现省略号。\n'
            '- highlight_reason：18～44 个汉字，直接告诉用户「为什么值得记 / 下一步怎么用或怎么避坑」（例如：谈合作时的风险底线、'
            '延期风险截止日期、可直接套用的脚本公式、减少流失的产品改动）。\n'
            '严禁表达：\n'
            '- 严禁「讨论了…」「本次对话…」「会议复盘了…」「录音提到…」「对话提及…」「这直接指出了…」「明确了…方向」等第三人称汇报腔或空洞夸赞。\n'
            '- 严禁把午饭/外卖/寒暄/口吃（如「嗯就是」「没卖没卖」）写进高光。\n'
        )
    else:
        lang_rules = (
            'Output language: English. Preserve proper nouns, acronyms, and exact numbers.\n'
            'Length targets:\n'
            '- highlight_quote: 12–28 words, direct crisp takeaway with concrete numbers, deadlines, contrasts, or rules.\n'
            '- highlight_reason: 10–22 words explaining concrete usefulness to the user (how to act on, reuse, or protect against it).\n'
            'Strictly forbid third-person meta wrappers ("Discussed...", "This meeting covered...", "Captures the key pivot") '
            'and filler/small talk.\n'
        )

    return (
        'You are curating daily highlight cards for a busy founder/creator from their recorded conversations.\n'
        'For EACH conversation below, extract the single MOST HELPFUL, concrete takeaway worth resurfacing on their home screen.\n\n'
        f'{lang_rules}'
        'GROUNDING & QUALITY RULES:\n'
        '1. Strictly grounded in the transcript. NEVER invent numbers, percentages, dates, names, or terms not stated in the transcript.\n'
        '   Pay special attention to distinctions (e.g., profit vs. revenue, proposal vs. confirmed decision, deadline vs. estimate).\n'
        '2. Keep BOTH sides of high-value contrasts when present (e.g., A/B test numbers before AND after, current status AND blocker/deadline).\n'
        '3. Skip small talk/chatter completely (e.g., lunch orders, greetings) even if mentioned in the title or overview.\n'
        '4. `highlight_segment_ids`: copy ONLY exact `[segment-id]` keys that directly support `highlight_quote` (never hallucinate IDs).\n'
        '5. `value_type`: one of "decision", "insight", "rule", "risk", "story".\n'
        '6. `usefulness_score`: integer 1–5 rating how genuinely useful this highlight is to keep or act on '
        '(5 = critical decision/deadline/high-ROI rule, 4 = strong actionable insight/feedback, 3 = useful fact, '
        '2 = weak, 1 = chatter/filler).\n\n'
        'Return ONLY a valid JSON object matching:\n'
        '{"highlights": [{"conversation_id": "...", "highlight_quote": "...", "highlight_reason": "...", '
        '"highlight_segment_ids": ["..."], "value_type": "decision|insight|rule|risk|story", "usefulness_score": 4}]}\n\n'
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
    """Distill crisp, grounded, user-helpful highlights in one batched LLM call.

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
            if not quote or not reason:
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

            raw_type = str(row.get('value_type') or 'insight').strip().lower()
            value_type: HighlightValueType = raw_type if raw_type in _VALID_VALUE_TYPES else 'insight'  # type: ignore[assignment]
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
                value_type=value_type,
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

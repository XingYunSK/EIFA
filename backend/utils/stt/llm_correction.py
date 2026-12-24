"""Fail-open lightweight LLM homophone and vocabulary proofreading for transcripts."""

from __future__ import annotations

import json
import logging
import re
from collections.abc import Sequence

from models.transcript_segment import TranscriptSegment
from utils.llm.clients import get_llm

logger = logging.getLogger(__name__)

_MAX_BATCH_SEGMENTS = 40
_MAX_BATCH_CHARS = 3500
_FENCE_RE = re.compile(r'^```(?:json)?\s*|\s*```$', re.IGNORECASE)


def _content_text(response: object) -> str:
    content = getattr(response, 'content', response)
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for item in content:
            if isinstance(item, str):
                parts.append(item)
            elif isinstance(item, dict) and isinstance(item.get('text'), str):
                parts.append(item['text'])
        return ''.join(parts)
    return str(content or '')


def _extract_json_object(raw: str) -> dict[str, str]:
    cleaned = _FENCE_RE.sub('', (raw or '').strip()).strip()
    if not cleaned:
        return {}
    start = cleaned.find('{')
    end = cleaned.rfind('}')
    if start == -1 or end == -1 or end < start:
        return {}
    parsed = json.loads(cleaned[start : end + 1])
    if not isinstance(parsed, dict):
        return {}
    out: dict[str, str] = {}
    for key, value in parsed.items():
        if isinstance(value, str):
            out[str(key).strip()] = value.strip()
    return out


def _is_safe_replacement(old_text: str, new_text: str) -> bool:
    old_clean = old_text.strip()
    new_clean = new_text.strip()
    if not new_clean or new_clean == old_clean:
        return False
    old_len = max(1, len(old_clean))
    new_len = len(new_clean)
    if old_len <= 4:
        return new_len <= max(6, old_len + 3)
    ratio = new_len / old_len
    return 0.55 <= ratio <= 1.50


def _build_batches(segments: Sequence[TranscriptSegment]) -> list[list[tuple[int, str]]]:
    batches: list[list[tuple[int, str]]] = []
    current: list[tuple[int, str]] = []
    chars = 0
    for idx, seg in enumerate(segments):
        text = (getattr(seg, 'text', '') or '').strip()
        if not text:
            continue
        if current and (len(current) >= _MAX_BATCH_SEGMENTS or chars + len(text) > _MAX_BATCH_CHARS):
            batches.append(current)
            current = []
            chars = 0
        current.append((idx, text))
        chars += len(text)
    if current:
        batches.append(current)
    return batches


def correct_transcript_segments(
    segments: list[TranscriptSegment],
    *,
    vocabulary: Sequence[str] = (),
    language: str = 'zh',
    timeout_seconds: float = 35.0,
) -> list[TranscriptSegment]:
    """Fix obvious homophones, domain terms, and broken punctuation without altering structure.

    Always preserves segment count, ids, timestamps, and speaker assignments.
    Fails open and returns the original segments on any LLM or parsing error.
    """
    if not segments:
        return segments
    batches = _build_batches(segments)
    if not batches:
        return segments

    deduped_vocab = [
        term.strip()
        for term in dict.fromkeys(str(v) for v in (vocabulary or ()) if v)
        if 1 < len(term.strip()) <= 40
    ][:100]
    vocab_line = f'参考词表：{", ".join(deduped_vocab)}\n' if deduped_vocab else ''

    try:
        llm = get_llm('conv_structure', request_timeout=timeout_seconds)
    except Exception as error:
        logger.warning('LLM transcript correction unavailable exception_type=%s', type(error).__name__)
        return segments

    updated = list(segments)
    for batch in batches:
        lines_in = '\n'.join(f'{idx}|{text}' for idx, text in batch)
        prompt = (
            f'你是语音转写同音错字校对器（主要语言：{language or "zh"}）。以下是逐句转写（格式：序号|文本）。\n'
            f'{vocab_line}'
            '严格规则：\n'
            '1. 仅修正明显的同音错字、近音错词、参考词表里的专有名词/品牌拼写、以及明显错断标点。\n'
            '2. 严禁增删句子、严禁改写原意或润色口语、严禁合并或拆分序号。\n'
            '3. 仅输出有修改的行，格式为 JSON 对象 {"序号": "修正后文本"}；无需修改的行不要输出，无修改时输出 {}。\n\n'
            f'{lines_in}'
        )
        try:
            response = llm.invoke(prompt)
            fixes = _extract_json_object(_content_text(response))
        except Exception as error:
            logger.warning('LLM transcript correction batch failed exception_type=%s', type(error).__name__)
            continue
        for idx, old_text in batch:
            candidate = fixes.get(str(idx))
            if candidate and _is_safe_replacement(old_text, candidate):
                seg = updated[idx]
                updated[idx] = seg.model_copy(update={'text': candidate})
    return updated

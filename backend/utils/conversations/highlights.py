"""Daily highlight selection, scoring, and evidence stitching."""

from __future__ import annotations

import math
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Mapping, Optional, Sequence

import database.conversations as conversations_db
from models.transcript_segment import legacy_conversation_segment_id
from utils.llm.highlight_distillation import (
    distill_highlights_batch,
    is_meta_summary_text,
    needs_highlight_distillation,
)
from utils.other.list_budget import ListReadBudget

DEFAULT_HIGHLIGHT_LIMIT = 5
MAX_HIGHLIGHT_LIMIT = 10
MAX_HIGHLIGHT_WINDOW_DAYS = 7
MAX_FALLBACK_DAYS = 14
MAX_CANDIDATE_SCAN = 200

_FILLER_UTTERANCES = frozenset(
    {
        'ok',
        'okay',
        'k',
        'kk',
        'yeah',
        'yea',
        'yes',
        'yep',
        'yup',
        'no',
        'nope',
        'nah',
        'uh',
        'um',
        'uhhuh',
        'hmm',
        'mhm',
        'sure',
        'right',
        'alright',
        'thanks',
        'thankyou',
        'cool',
        'nice',
        'great',
        'gotit',
        '嗯',
        '嗯嗯',
        '哦',
        '喔',
        '啊',
        '好',
        '好的',
        '好吧',
        '对',
        '对的',
        '是的',
        '是',
        '行',
        '没问题',
        '谢谢',
        '哈哈',
    }
)


def _to_utc_datetime(value: Any) -> Optional[datetime]:
    if isinstance(value, datetime):
        return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)
    if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
        return datetime.fromtimestamp(value, tz=timezone.utc)
    if isinstance(value, str):
        raw = value.strip()
        if not raw:
            return None
        try:
            parsed = datetime.fromisoformat(raw.replace('Z', '+00:00'))
            return parsed.replace(tzinfo=timezone.utc) if parsed.tzinfo is None else parsed.astimezone(timezone.utc)
        except ValueError:
            return None
    return None


def _is_cjk_char(ch: str) -> bool:
    code = ord(ch)
    return 0x4E00 <= code <= 0x9FFF or 0x3400 <= code <= 0x4DBF or 0x3040 <= code <= 0x30FF or 0xAC00 <= code <= 0xD7AF


def _finite_number(value: Any) -> Optional[float]:
    if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
        return float(value)
    return None


def is_filler_utterance(text: str) -> bool:
    """Return True for short low-information backchannels or filler acknowledgements."""
    normalized = ''.join(ch for ch in unicodedata.normalize('NFKC', text or '').casefold() if ch.isalnum())
    if not normalized:
        return True
    if normalized in _FILLER_UTTERANCES:
        return True
    if any(_is_cjk_char(ch) for ch in normalized):
        return len(normalized) <= 2
    return len(normalized) <= 4


def _valid_ordered_segments(conv: Mapping[str, Any]) -> List[Dict[str, Any]]:
    conv_id = str(conv.get('id') or '')
    raw_segments = conv.get('transcript_segments') or []
    valid: List[Dict[str, Any]] = []
    for index, seg in enumerate(raw_segments):
        if not isinstance(seg, Mapping):
            continue
        start = _finite_number(seg.get('start'))
        end = _finite_number(seg.get('end'))
        text = str(seg.get('text') or '').strip()
        if start is None or end is None or start < 0 or end <= start or not text:
            continue
        seg_id = str(seg.get('id') or '').strip() or (legacy_conversation_segment_id(conv_id, index) if conv_id else '')
        if not seg_id:
            continue
        copy = dict(seg)
        copy['id'] = seg_id
        copy['start'] = start
        copy['end'] = end
        copy['text'] = text
        valid.append(copy)
    return valid


def _speaker_key(seg: Mapping[str, Any]) -> tuple[str, Any]:
    if seg.get('is_user'):
        return ('user', None)
    speaker_id = seg.get('speaker_id')
    if speaker_id is not None:
        return ('id', speaker_id)
    speaker = str(seg.get('speaker') or '').strip()
    return ('label', speaker) if speaker else ('unknown', None)


def _join_segment_texts(texts: Sequence[str], *, max_chars: int) -> str:
    if not texts:
        return ''
    joined = ''
    for part in texts:
        piece = part.strip()
        if not piece:
            continue
        if not joined:
            joined = piece
            continue
        separator = '' if (_is_cjk_char(joined[-1]) or _is_cjk_char(piece[0])) else ' '
        candidate = f'{joined}{separator}{piece}'
        if len(candidate) > max_chars:
            break
        joined = candidate
    return joined[:max_chars].strip()


def stitch_adjacent_segments(
    ordered_segments: Sequence[Mapping[str, Any]],
    seed_indices: Sequence[int],
    *,
    max_gap_seconds: float = 2.5,
    min_chars: int = 18,
    max_chars: int = 220,
) -> Optional[Dict[str, Any]]:
    """Expand short or multi-segment evidence across consecutive same-speaker turns."""
    valid_seeds = sorted({idx for idx in seed_indices if 0 <= idx < len(ordered_segments)})
    if not valid_seeds:
        return None

    start_idx = valid_seeds[0]
    end_idx = valid_seeds[0]
    speaker = _speaker_key(ordered_segments[start_idx])

    for idx in valid_seeds[1:]:
        if idx != end_idx + 1:
            break
        seg = ordered_segments[idx]
        prev = ordered_segments[end_idx]
        if _speaker_key(seg) != speaker or float(seg['start']) - float(prev['end']) > max_gap_seconds:
            break
        preview = _join_segment_texts(
            [str(ordered_segments[i]['text']) for i in range(start_idx, idx + 1)],
            max_chars=max_chars,
        )
        if len(preview) > max_chars:
            break
        end_idx = idx

    current_text = _join_segment_texts(
        [str(ordered_segments[i]['text']) for i in range(start_idx, end_idx + 1)],
        max_chars=max_chars,
    )
    while len(current_text) < min_chars and end_idx + 1 < len(ordered_segments):
        nxt = ordered_segments[end_idx + 1]
        cur = ordered_segments[end_idx]
        if _speaker_key(nxt) != speaker or float(nxt['start']) - float(cur['end']) > max_gap_seconds:
            break
        candidate = _join_segment_texts(
            [str(ordered_segments[i]['text']) for i in range(start_idx, end_idx + 2)],
            max_chars=max_chars,
        )
        if len(candidate) <= len(current_text):
            break
        end_idx += 1
        current_text = candidate

    chosen = ordered_segments[start_idx : end_idx + 1]
    return {
        'segment_id': str(chosen[0]['id']),
        'segment_ids': [str(seg['id']) for seg in chosen],
        'quote': current_text,
        'start': float(chosen[0]['start']),
        'end': float(chosen[-1]['end']),
    }


def conversation_occurred_at(conv: Mapping[str, Any]) -> Optional[datetime]:
    """Match Flutter ServerConversation.occurredAt in UTC."""
    recorded_start = _to_utc_datetime(conv.get('recorded_start'))
    if recorded_start is not None:
        return recorded_start
    started_at = _to_utc_datetime(conv.get('started_at'))
    if started_at is None:
        return _to_utc_datetime(conv.get('created_at'))
    raw_segments = conv.get('transcript_segments') or []
    starts = [
        val
        for seg in raw_segments
        if isinstance(seg, Mapping) and (val := _finite_number(seg.get('start'))) is not None
    ]
    if not starts:
        return started_at
    return started_at + timedelta(seconds=min(starts))


def is_highlight_eligible(conv: Mapping[str, Any], start_utc: datetime, end_utc: datetime) -> bool:
    """Return True if a conversation qualifies as a highlight candidate for [start_utc, end_utc)."""
    if conv.get('status') != 'completed':
        return False
    if conv.get('is_locked') or conv.get('discarded') or conv.get('deleted'):
        return False
    merged = conv.get('sync_merged_into')
    if isinstance(merged, str) and merged.strip():
        return False
    occurred = conversation_occurred_at(conv)
    if occurred is None or occurred < start_utc or occurred >= end_utc:
        return False
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    salience = structured.get('salience')
    if salience == 'highlight':
        return True
    if salience == 'background':
        return False
    overview = str(structured.get('overview') or '').strip()
    sections = structured.get('sections') or []
    return bool(overview or sections)


_MD_LIST_PREFIX_RE = re.compile(r'^\s*(?:[-*+]|#+)\s+')
_MD_BOLD_RE = re.compile(r'\*\*([^*]+)\*\*')
_VALUE_NUMBER_RE = re.compile(r'\d+(?:\.\d+)?%|\d+\s*(?:万|亿|千|百|倍|天|周|月|年|元|块|条|次|秒|分钟|小时)')
_VALUE_SIGNAL_RE = re.compile(
    r'决定|确认|敲定|抽成|分润|利润|底线|原则|关键|核心|必须|禁止|避免|但是|改为|改成|建议|风险|否则|延期|截止|'
    r'留存|转化|私信|续订|一键|流失|'
    r'\b(?:decided|agreed|confirmed|deadline|risk|rule|must|avoid|however|instead|recommend|conversion|retention)\b',
    re.IGNORECASE,
)


def _clean_highlight_fallback_text(text: str) -> str:
    """Strip markdown list prefixes, bold markers, and excess whitespace for card copy."""
    if not text:
        return ''
    parts: List[str] = []
    for raw_line in text.splitlines():
        line = _MD_LIST_PREFIX_RE.sub('', raw_line.strip())
        line = _MD_BOLD_RE.sub(r'\1', line)
        line = ' '.join(line.split()).strip()
        if line:
            parts.append(line)
    return '；'.join(parts)


def _candidate_richness(cand: Mapping[str, Any]) -> int:
    score = 1000 if cand.get('source') == 'claim' else 0
    reason = str(cand.get('reason') or '').strip()
    quote = str(cand.get('quote') or '').strip()
    text = reason or quote
    if reason:
        score += 100 + min(len(reason), 90)
    if _VALUE_NUMBER_RE.search(text):
        score += 120
    if _VALUE_SIGNAL_RE.search(text):
        score += 100
    if is_meta_summary_text(reason):
        score -= 180
    return score


def _best_non_filler_candidate(candidates: Sequence[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
    if not candidates:
        return None
    non_fillers = [cand for cand in candidates if not is_filler_utterance(cand['quote'])]
    pool = non_fillers or candidates
    return max(pool, key=_candidate_richness)


def _resolve_api_highlight_text(
    conv: Mapping[str, Any],
    evidence: Optional[Mapping[str, Any]],
    *,
    is_primary: bool = True,
) -> tuple[Optional[str], Optional[str]]:
    """Return AI-first (quote, reason) for /v1/conversations/highlights responses."""
    if evidence and evidence.get('explicit'):
        quote = str(evidence.get('quote') or '').strip() or None
        reason = str(evidence.get('reason') or '').strip() or None
        return quote, reason

    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    overview = str(structured.get('overview') or '').strip()
    title = str(structured.get('title') or '').strip()
    ev_reason = str(evidence.get('reason') or '').strip() if evidence else ''
    ev_source = evidence.get('source') if evidence else None
    raw_excerpt = str(evidence.get('quote') or '').strip() if evidence else ''

    if ev_source == 'claim' and ev_reason and not is_meta_summary_text(ev_reason):
        quote: Optional[str] = ev_reason
    elif is_primary and overview and not is_meta_summary_text(overview):
        quote = overview
    elif ev_reason and not is_meta_summary_text(ev_reason):
        quote = ev_reason
    elif raw_excerpt:
        quote = raw_excerpt
    elif overview:
        quote = overview
    elif ev_reason:
        quote = ev_reason
    elif title:
        quote = title
    else:
        quote = None

    reason = raw_excerpt if (raw_excerpt and quote and raw_excerpt != quote) else None
    return quote, reason


def _collect_highlight_candidates(conv: Mapping[str, Any]) -> List[Dict[str, Any]]:
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    ordered = _valid_ordered_segments(conv)
    index_by_id = {seg['id']: idx for idx, seg in enumerate(ordered)}
    candidates: List[Dict[str, Any]] = []

    for claim in structured.get('note_claims') or []:
        if not isinstance(claim, Mapping):
            continue
        reason = str(claim.get('text') or '').strip()
        for ev in claim.get('evidence_sources') or []:
            if not isinstance(ev, Mapping) or ev.get('source_kind') != 'speech':
                continue
            ref = str(ev.get('source_ref') or '').strip()
            idx = index_by_id.get(ref)
            if idx is None:
                continue
            stitched = stitch_adjacent_segments(ordered, [idx])
            if stitched is not None:
                candidates.append(
                    {
                        'quote': stitched['quote'],
                        'reason': reason,
                        'segment_id': stitched['segment_id'],
                        'segment_ids': stitched['segment_ids'],
                        'segment_start': stitched['start'],
                        'segment_end': stitched['end'],
                        'explicit': False,
                        'source': 'claim',
                    }
                )

    for section in structured.get('sections') or []:
        if not isinstance(section, Mapping):
            continue
        heading = _clean_highlight_fallback_text(str(section.get('heading') or '').strip())
        body = _clean_highlight_fallback_text(str(section.get('body_markdown') or '').strip())
        section_reason = f'{heading}：{body}' if (heading and body) else (heading or body)
        for sid in section.get('source_segment_ids') or []:
            idx = index_by_id.get(str(sid or '').strip())
            if idx is None:
                continue
            stitched = stitch_adjacent_segments(ordered, [idx])
            if stitched is not None:
                candidates.append(
                    {
                        'quote': stitched['quote'],
                        'reason': section_reason,
                        'segment_id': stitched['segment_id'],
                        'segment_ids': stitched['segment_ids'],
                        'segment_start': stitched['start'],
                        'segment_end': stitched['end'],
                        'explicit': False,
                        'source': 'section',
                    }
                )
    return candidates


def select_highlight_evidences(
    conv: Mapping[str, Any],
    *,
    max_per_conversation: int = DEFAULT_HIGHLIGHT_LIMIT,
) -> List[Dict[str, Any]]:
    """Return up to [max_per_conversation] distinct highlight moments from [conv]."""
    primary = select_highlight_evidence(conv)
    results: List[Dict[str, Any]] = []
    seen_segments: set[str] = set()
    seen_reasons: set[str] = set()

    def _add(item: Optional[Dict[str, Any]]) -> None:
        if item is None:
            return
        seg_id = str(item.get('segment_id') or '').strip()
        reason_key = str(item.get('reason') or item.get('quote') or '').strip()
        if seg_id and seg_id in seen_segments:
            return
        if reason_key and reason_key in seen_reasons:
            return
        if seg_id:
            seen_segments.add(seg_id)
        if reason_key:
            seen_reasons.add(reason_key)
        results.append(item)

    _add(primary)
    if len(results) >= max_per_conversation:
        return results

    candidates = _collect_highlight_candidates(conv)
    ordered_candidates = sorted(
        [c for c in candidates if not is_filler_utterance(str(c.get('quote') or ''))],
        key=_candidate_richness,
        reverse=True,
    )
    for cand in ordered_candidates:
        _add(cand)
        if len(results) >= max_per_conversation:
            break
    return results


def select_highlight_evidence(conv: Mapping[str, Any]) -> Optional[Dict[str, Any]]:
    """Pick the strongest highlight quote, segment coordinates, and reason."""
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    ordered = _valid_ordered_segments(conv)
    index_by_id = {seg['id']: idx for idx, seg in enumerate(ordered)}

    explicit_quote = str(structured.get('highlight_quote') or '').strip()
    explicit_reason = str(structured.get('highlight_reason') or '').strip()
    explicit_ids = [
        str(sid).strip()
        for sid in (structured.get('highlight_segment_ids') or [])
        if isinstance(sid, str) and sid.strip()
    ]
    explicit_indices = [index_by_id[sid] for sid in explicit_ids if sid in index_by_id]
    if explicit_indices:
        stitched = stitch_adjacent_segments(ordered, explicit_indices)
        if stitched is not None:
            return {
                'quote': explicit_quote or stitched['quote'],
                'reason': explicit_reason,
                'segment_id': stitched['segment_id'],
                'segment_ids': stitched['segment_ids'],
                'segment_start': stitched['start'],
                'segment_end': stitched['end'],
                'explicit': True,
                'source': 'explicit',
            }

    candidates = _collect_highlight_candidates(conv)

    chosen = _best_non_filler_candidate(candidates)
    if explicit_quote and (chosen is None or not is_filler_utterance(explicit_quote)):
        if chosen is not None and not explicit_ids:
            return {
                'quote': explicit_quote,
                'reason': explicit_reason or chosen['reason'],
                'segment_id': chosen['segment_id'],
                'segment_ids': chosen['segment_ids'],
                'segment_start': chosen['segment_start'],
                'segment_end': chosen['segment_end'],
                'explicit': True,
                'source': 'explicit',
            }
        if chosen is None:
            return {
                'quote': explicit_quote,
                'reason': explicit_reason,
                'segment_id': None,
                'segment_ids': [],
                'segment_start': None,
                'segment_end': None,
                'explicit': True,
                'source': 'explicit',
            }
    return chosen


def _duration_minutes(conv: Mapping[str, Any]) -> float:
    started = _to_utc_datetime(conv.get('started_at'))
    finished = _to_utc_datetime(conv.get('finished_at'))
    if started is not None and finished is not None and finished > started:
        return max(0.0, (finished - started).total_seconds() / 60.0)
    ordered = _valid_ordered_segments(conv)
    if ordered:
        return max(0.0, (float(ordered[-1]['end']) - float(ordered[0]['start'])) / 60.0)
    return 0.0


def score_highlight_conversation(conv: Mapping[str, Any], evidence: Optional[Mapping[str, Any]]) -> float:
    """Rank highlight candidates by salience, user signals, evidence quality, and note richness."""
    structured = conv.get('structured') if isinstance(conv.get('structured'), Mapping) else {}
    score = 0.0
    if structured.get('salience') == 'highlight':
        score += 3.0
    if conv.get('starred'):
        score += 2.5
    if structured.get('highlight_quote') or structured.get('highlight_segment_ids'):
        score += 1.5
    raw_photos = conv.get('photos') or []
    has_active_photo = any(isinstance(p, Mapping) and not p.get('discarded') for p in raw_photos)
    if conv.get('has_photos') is True or has_active_photo:
        score += 1.0
    if evidence and evidence.get('quote') and not is_filler_utterance(str(evidence.get('quote') or '')):
        score += 0.8
    claims_count = len(structured.get('note_claims') or [])
    sections_count = len(structured.get('sections') or [])
    actions_count = len(structured.get('action_items') or [])
    score += min(claims_count, 5) * 0.2
    score += min(sections_count, 4) * 0.25
    score += min(actions_count, 3) * 0.2
    score += min(_duration_minutes(conv), 30.0) * 0.05
    return round(score, 4)


def _attach_cover_photo(uid: str, conv: Dict[str, Any]) -> None:
    if conv.get('has_photos') is False:
        return
    if any(isinstance(p, Mapping) and not p.get('discarded') and p.get('base64') for p in conv.get('photos') or []):
        return
    try:
        photos = conversations_db.get_conversation_photos(uid, conv['id'])
    except Exception:
        return
    valid = [p for p in (photos or []) if isinstance(p, Mapping) and not p.get('discarded') and p.get('base64')]
    if valid:
        conv['photos'] = [dict(valid[0])]


def _normalize_legacy_segment_ids(conv: Dict[str, Any]) -> None:
    conv_id = str(conv.get('id') or '')
    for index, row in enumerate(conv.get('transcript_segments') or []):
        if isinstance(row, dict) and not row.get('id') and conv_id:
            row['id'] = legacy_conversation_segment_id(conv_id, index)


def get_daily_highlights(
    uid: str,
    *,
    start_date: datetime,
    end_date: datetime,
    limit: int = DEFAULT_HIGHLIGHT_LIMIT,
    fallback_days: int = 0,
    tz_offset_minutes: Optional[int] = None,
    budget: Optional[ListReadBudget] = None,
    heal_locked: Optional[Callable[[str, List[Dict[str, Any]]], None]] = None,
    use_llm_distillation: bool = False,
    force_refresh: bool = False,
) -> Dict[str, Any]:
    """Fetch, rank, and enrich the top-K highlights for [start_date, end_date), with optional recent-day fallback."""
    start_utc = _to_utc_datetime(start_date)
    end_utc = _to_utc_datetime(end_date)
    if start_utc is None or end_utc is None or start_utc >= end_utc:
        raise ValueError('start_date must be earlier than end_date')

    bounded_limit = max(1, min(limit, MAX_HIGHLIGHT_LIMIT))
    bounded_fallback = max(0, min(fallback_days, MAX_FALLBACK_DAYS))
    query_start_utc = start_utc - timedelta(days=bounded_fallback)
    local_tz = timezone(timedelta(minutes=max(-840, min(840, tz_offset_minutes or 0))))

    conversations = conversations_db.get_conversations_without_photos(
        uid,
        limit=MAX_CANDIDATE_SCAN,
        offset=0,
        include_discarded=False,
        statuses=['completed'],
        start_date=query_start_utc,
        budget=budget,
        list_fields_only=False,
    )
    if heal_locked is not None and conversations:
        heal_locked(uid, conversations)

    primary_ranked: List[tuple[float, datetime, Dict[str, Any], Optional[Dict[str, Any]]]] = []
    fallback_buckets: Dict[str, List[tuple[float, datetime, Dict[str, Any], Optional[Dict[str, Any]]]]] = {}

    for raw in conversations:
        if not isinstance(raw, dict):
            continue
        _normalize_legacy_segment_ids(raw)
        if is_highlight_eligible(raw, start_utc, end_utc):
            occurred = conversation_occurred_at(raw)
            if occurred is None:
                continue
            evidence = select_highlight_evidence(raw)
            score = score_highlight_conversation(raw, evidence)
            primary_ranked.append((score, occurred, raw, evidence))
        elif bounded_fallback > 0 and is_highlight_eligible(raw, query_start_utc, start_utc):
            occurred = conversation_occurred_at(raw)
            if occurred is None:
                continue
            evidence = select_highlight_evidence(raw)
            score = score_highlight_conversation(raw, evidence)
            day_str = occurred.astimezone(local_tz).date().isoformat()
            fallback_buckets.setdefault(day_str, []).append((score, occurred, raw, evidence))

    is_fallback = False
    resolved_date: Optional[str] = None
    if primary_ranked:
        ranked = primary_ranked
        resolved_date = start_utc.astimezone(local_tz).date().isoformat()
    elif fallback_buckets:
        latest_day = max(fallback_buckets.keys())
        ranked = fallback_buckets[latest_day]
        is_fallback = True
        resolved_date = latest_day
    else:
        ranked = []

    ranked.sort(key=lambda item: (item[0], item[1]), reverse=True)

    expanded: List[tuple[float, Dict[str, Any], Optional[Dict[str, Any]], bool]] = [
        (score, conv, evidence, True) for score, _occurred, conv, evidence in ranked
    ]
    if len(expanded) < bounded_limit:
        for score, _occurred, conv, primary_ev in ranked:
            moments = select_highlight_evidences(conv, max_per_conversation=bounded_limit)
            primary_seg = str(primary_ev.get('segment_id') or '').strip() if primary_ev else ''
            extra_idx = 1
            for moment in moments:
                moment_seg = str(moment.get('segment_id') or '').strip()
                if moment is primary_ev or (primary_seg and moment_seg == primary_seg):
                    continue
                expanded.append((round(max(0.01, score - 0.05 * extra_idx), 4), conv, moment, False))
                extra_idx += 1
                if len(expanded) >= bounded_limit:
                    break
            if len(expanded) >= bounded_limit:
                break

    total_candidates = len(expanded)
    selected = expanded[:bounded_limit]

    items: List[Dict[str, Any]] = []
    convs_needing_distill: List[Dict[str, Any]] = []
    seen_distill_ids: set[str] = set()
    for score, conv, evidence, is_primary in selected:
        _attach_cover_photo(uid, conv)
        quote, reason = _resolve_api_highlight_text(conv, evidence, is_primary=is_primary)
        cid = str(conv.get('id') or '')
        if use_llm_distillation and is_primary and cid and cid not in seen_distill_ids:
            if needs_highlight_distillation(conv, quote, reason):
                convs_needing_distill.append(conv)
                seen_distill_ids.add(cid)
        items.append(
            {
                'conversation_id': cid,
                'conversation': conv,
                'quote': quote,
                'reason': reason,
                'segment_id': evidence.get('segment_id') if evidence else None,
                'segment_start': evidence.get('segment_start') if evidence else None,
                'segment_end': evidence.get('segment_end') if evidence else None,
                'score': score,
                '_is_primary': is_primary,
            }
        )

    if use_llm_distillation and convs_needing_distill:
        distilled_map = distill_highlights_batch(convs_needing_distill, force_refresh=force_refresh)
        if distilled_map:
            for item in items:
                if not item.get('_is_primary'):
                    continue
                distilled = distilled_map.get(item['conversation_id'])
                if distilled is None:
                    continue
                conv = item['conversation']
                is_worthy = bool(distilled.social_worthy and distilled.usefulness_score >= 3)
                item['_social_worthy'] = is_worthy
                item['social_angle'] = distilled.social_angle
                item['suggested_format'] = distilled.suggested_format
                penalty = 0.0 if is_worthy else -3.0
                item['score'] = round(
                    max(0.01, float(item['score']) + (distilled.usefulness_score - 3) * 1.2 + penalty),
                    4,
                )
                if not is_worthy:
                    continue

                item['quote'] = distilled.highlight_quote
                item['reason'] = distilled.highlight_reason

                ordered = _valid_ordered_segments(conv)
                index_by_id = {seg['id']: idx for idx, seg in enumerate(ordered)}
                matched_indices = [index_by_id[sid] for sid in distilled.highlight_segment_ids if sid in index_by_id]
                if matched_indices:
                    stitched = stitch_adjacent_segments(ordered, matched_indices)
                    if stitched is not None:
                        item['segment_id'] = stitched['segment_id']
                        item['segment_start'] = stitched['start']
                        item['segment_end'] = stitched['end']

                if isinstance(conv.get('structured'), dict):
                    conv_structured = dict(conv['structured'])
                    conv_structured['highlight_quote'] = distilled.highlight_quote
                    conv_structured['highlight_reason'] = distilled.highlight_reason
                    if distilled.highlight_segment_ids:
                        conv_structured['highlight_segment_ids'] = list(distilled.highlight_segment_ids)
                    conv['structured'] = conv_structured

            items = [item for item in items if item.get('_social_worthy') is not False]
            items.sort(key=lambda row: float(row.get('score') or 0.0), reverse=True)
            total_candidates = max(len(items), total_candidates - (len(selected) - len(items)))

    for item in items:
        item.pop('_is_primary', None)
        item.pop('_social_worthy', None)

    return {
        'highlights': items,
        'total_candidates': total_candidates,
        'truncated': bool(budget and budget.truncated),
        'resolved_date': resolved_date if items else None,
        'is_fallback': is_fallback if items else False,
    }

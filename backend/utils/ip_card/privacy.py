"""Deterministic privacy gate and public-snapshot projection for Personal IP Cards."""

from __future__ import annotations

import re
from typing import Any

from models.ip_card import IpCardDraft, PrivacyViolation, PublicCardView, PublicIdentityView
from utils.llm.highlight_distillation import is_meta_summary_text

_CN_MOBILE_RE = re.compile(r'(?<!\d)1[3-9]\d{9}(?!\d)')
_INTL_PHONE_RE = re.compile(r'\+\d{1,3}[\s-]?\d{6,14}')
_CN_ID_RE = re.compile(r'(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)')
_BANK_CARD_RE = re.compile(r'(?<!\d)\d{16,19}(?!\d)')
_EMAIL_RE = re.compile(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')
# Soft-warn only on explicit currency/price/salary figures so ordinary metrics
# ("5 年+", "200 人", "12,260 km", "30%+") do not generate false-positive noise.
_EXACT_AMOUNT_RE = re.compile(
    r'(?:[¥￥$]\s*\d[\d,]*(?:\.\d+)?|\d[\d,]*(?:\.\d+)?\s*(?:万元|亿元|万美元|美金|人民币|USD|CNY|RMB)'
    r'|(?:报价|薪资|年薪|月薪|底价|售价|成本)\s*(?:约|为|是)?\s*\d[\d,]*(?:\.\d+)?\s*(?:万|亿|千|元|块)?)',
    re.IGNORECASE,
)


def _check_text(
    text: str,
    *,
    field: str,
    item_id: str | None,
    never_mention: list[str],
    allow_email: bool = False,
    check_meta_tone: bool = False,
) -> tuple[list[PrivacyViolation], list[str]]:
    cleaned = (text or '').strip()
    if not cleaned:
        return [], []

    violations: list[PrivacyViolation] = []
    flags: list[str] = []
    lowered = cleaned.casefold()

    for term in never_mention:
        t = term.strip()
        if t and t.casefold() in lowered:
            violations.append(
                PrivacyViolation(
                    field=field,
                    item_id=item_id,
                    severity='block',
                    code='never_mention_hit',
                    message=f'命中隐私黑名单词「{t}」',
                    matched=t,
                )
            )
            if 'never_mention_hit' not in flags:
                flags.append('never_mention_hit')

    for regex, label in (
        (_CN_ID_RE, '身份证号'),
        (_CN_MOBILE_RE, '手机号'),
        (_INTL_PHONE_RE, '国际电话'),
        (_BANK_CARD_RE, '长数字卡号'),
    ):
        match = regex.search(cleaned)
        if match:
            violations.append(
                PrivacyViolation(
                    field=field,
                    item_id=item_id,
                    severity='block',
                    code='pii_detected',
                    message=f'检测到疑似{label}，发布前请删除或脱敏',
                    matched=match.group(0),
                )
            )
            if 'pii_detected' not in flags:
                flags.append('pii_detected')

    if not allow_email:
        email_match = _EMAIL_RE.search(cleaned)
        if email_match:
            violations.append(
                PrivacyViolation(
                    field=field,
                    item_id=item_id,
                    severity='block',
                    code='pii_detected',
                    message='正文中检测到邮箱地址，建议移至「联系方式」并按需设为仅扫码可见',
                    matched=email_match.group(0),
                )
            )
            if 'pii_detected' not in flags:
                flags.append('pii_detected')

    amount_match = _EXACT_AMOUNT_RE.search(cleaned)
    if amount_match:
        violations.append(
            PrivacyViolation(
                field=field,
                item_id=item_id,
                severity='warn',
                code='exact_amount',
                message=f'包含具体金额/报价「{amount_match.group(0)}」，请确认可对外展示',
                matched=amount_match.group(0),
            )
        )
        if 'exact_amount' not in flags:
            flags.append('exact_amount')

    if check_meta_tone and is_meta_summary_text(cleaned):
        violations.append(
            PrivacyViolation(
                field=field,
                item_id=item_id,
                severity='warn',
                code='meta_summary_tone',
                message='表述偏会议纪要口吻，建议改为更有个人风格的表达',
                matched=cleaned[:24],
            )
        )
        if 'meta_summary_tone' not in flags:
            flags.append('meta_summary_tone')

    return violations, flags


def scan_card_privacy(draft: IpCardDraft) -> tuple[list[PrivacyViolation], dict[str, list[str]]]:
    """Scan all non-private fields of [draft] for hard blockers and soft warnings.

    Returns ``(violations, risk_flags_by_item_id)``.
    """
    violations: list[PrivacyViolation] = []
    risk_map: dict[str, list[str]] = {}
    blacklist = list(draft.never_mention or [])

    def _merge(new_violations: list[PrivacyViolation], item_id: str | None, new_flags: list[str]) -> None:
        violations.extend(new_violations)
        if item_id and new_flags:
            bucket = risk_map.setdefault(item_id, [])
            for f in new_flags:
                if f not in bucket:
                    bucket.append(f)

    ident = draft.identity
    for field_name, value in (
        ('identity.display_name', ident.display_name),
        ('identity.domain_kicker', ident.domain_kicker),
        ('identity.role_headline', ident.role_headline),
        ('identity.tagline', ident.tagline),
        ('identity.city', ident.city),
        ('identity.now_focus', ident.now_focus),
        ('identity.looking_for', ident.looking_for),
    ):
        v, f = _check_text(value, field=field_name, item_id='identity', never_mention=blacklist)
        _merge(v, 'identity', f)

    for idx, para in enumerate(ident.bio_paragraphs):
        v, f = _check_text(
            para,
            field=f'identity.bio_paragraphs[{idx}]',
            item_id='identity',
            never_mention=blacklist,
            check_meta_tone=True,
        )
        _merge(v, 'identity', f)

    for metric in ident.key_metrics:
        if metric.visibility == 'private':
            continue
        for sub, value in (('value', metric.value), ('label', metric.label), ('context', metric.context)):
            v, f = _check_text(value, field=f'identity.key_metrics.{sub}', item_id=metric.id, never_mention=blacklist)
            _merge(v, metric.id, f)

    for link in ident.social_links:
        if link.visibility == 'private':
            continue
        allow_email = link.platform == 'email'
        for field_name, value in (
            (f'social_links.{link.platform}.label', link.label),
            (f'social_links.{link.platform}.value', link.value),
        ):
            v, f = _check_text(
                value,
                field=field_name,
                item_id=link.id,
                never_mention=blacklist,
                allow_email=allow_email,
            )
            _merge(v, link.id, f)

    for item in draft.specialties:
        if item.visibility == 'private':
            continue
        v1, f1 = _check_text(item.title, field='specialties.title', item_id=item.id, never_mention=blacklist)
        v2, f2 = _check_text(
            item.proof, field='specialties.proof', item_id=item.id, never_mention=blacklist, check_meta_tone=True
        )
        _merge([*v1, *v2], item.id, [*f1, *f2])

    for item in draft.experiences:
        if item.visibility == 'private':
            continue
        for sub, val, tone in (
            ('title', item.title, False),
            ('role', item.role, False),
            ('period', item.period, False),
            ('highlight_result', item.highlight_result, False),
            ('summary', item.summary, True),
        ):
            v, f = _check_text(
                val, field=f'experiences.{sub}', item_id=item.id, never_mention=blacklist, check_meta_tone=tone
            )
            _merge(v, item.id, f)

    for item in draft.opinions:
        if item.visibility == 'private':
            continue
        for sub, val, tone in (
            ('topic_tag', item.topic_tag, False),
            ('headline', item.headline, False),
            ('quote', item.quote, True),
            ('note', item.note, True),
            ('example', item.example, True),
        ):
            v, f = _check_text(
                val, field=f'opinions.{sub}', item_id=item.id, never_mention=blacklist, check_meta_tone=tone
            )
            _merge(v, item.id, f)

    for item in draft.activities:
        if item.visibility == 'private':
            continue
        for sub, val, tone in (
            ('name', item.name, False),
            ('organizer', item.organizer, False),
            ('role', item.role, False),
            ('takeaway', item.takeaway, True),
        ):
            v, f = _check_text(
                val, field=f'activities.{sub}', item_id=item.id, never_mention=blacklist, check_meta_tone=tone
            )
            _merge(v, item.id, f)

    if draft.beyond_work.visibility != 'private':
        bw = draft.beyond_work
        for tag in bw.persona_tags:
            v, f = _check_text(tag, field='beyond_work.persona_tags', item_id='beyond_work', never_mention=blacklist)
            _merge(v, 'beyond_work', f)
        v, f = _check_text(bw.motto, field='beyond_work.motto', item_id='beyond_work', never_mention=blacklist)
        _merge(v, 'beyond_work', f)
        for vo in bw.value_order:
            v1, f1 = _check_text(vo.name, field='beyond_work.value_order.name', item_id='beyond_work', never_mention=blacklist)
            v2, f2 = _check_text(
                vo.keywords, field='beyond_work.value_order.keywords', item_id='beyond_work', never_mention=blacklist
            )
            _merge([*v1, *v2], 'beyond_work', [*f1, *f2])
        for tr in bw.traits:
            v1, f1 = _check_text(tr.title, field='beyond_work.traits.title', item_id='beyond_work', never_mention=blacklist)
            v2, f2 = _check_text(
                tr.detail, field='beyond_work.traits.detail', item_id='beyond_work', never_mention=blacklist
            )
            _merge([*v1, *v2], 'beyond_work', [*f1, *f2])

    if draft.topics.visibility != 'private':
        for bucket_name, values in (
            ('open_to_talk', draft.topics.open_to_talk),
            ('can_help', draft.topics.can_help),
            ('not_interested', draft.topics.not_interested),
        ):
            for value in values:
                v, f = _check_text(value, field=f'topics.{bucket_name}', item_id='topics', never_mention=blacklist)
                _merge(v, 'topics', f)

    return violations, risk_map


def apply_risk_flags(draft: IpCardDraft, risk_map: dict[str, list[str]]) -> IpCardDraft:
    """Attach computed risk_flags back onto draft items (never changes user locks)."""
    return draft.model_copy(
        update={
            'specialties': [i.model_copy(update={'risk_flags': risk_map.get(i.id, [])}) for i in draft.specialties],
            'experiences': [i.model_copy(update={'risk_flags': risk_map.get(i.id, [])}) for i in draft.experiences],
            'opinions': [i.model_copy(update={'risk_flags': risk_map.get(i.id, [])}) for i in draft.opinions],
            'activities': [i.model_copy(update={'risk_flags': risk_map.get(i.id, [])}) for i in draft.activities],
        }
    )


def _project_view(draft: IpCardDraft, *, scope: str) -> dict[str, Any]:
    allowed = {'public'} if scope == 'public' else {'public', 'circle'}
    ident = draft.identity
    social_links = [
        {
            'platform': link.platform,
            'label': link.label,
            'value': link.value,
        }
        for link in ident.social_links
        if link.visibility in allowed and (link.label.strip() or link.value.strip())
    ]
    key_metrics = [
        {
            'value': m.value,
            'label': m.label,
            'context': m.context,
        }
        for m in ident.key_metrics
        if m.visibility in allowed and m.value.strip() and m.label.strip()
    ]

    specialties = [
        {'title': item.title, 'proof': item.proof}
        for item in draft.specialties
        if item.visibility in allowed and item.title.strip()
    ]
    experiences = [
        {
            'title': item.title,
            'role': item.role,
            'period': item.period,
            'highlight_result': item.highlight_result,
            'summary': item.summary,
            'status': item.status,
            'link': item.link,
        }
        for item in draft.experiences
        if item.visibility in allowed and item.title.strip()
    ]
    opinions = [
        {
            'topic_tag': item.topic_tag,
            'headline': item.headline,
            'quote': item.quote,
            'note': item.note,
            'example': item.example,
            'angle': item.angle,
        }
        for item in draft.opinions
        if item.visibility in allowed and (item.headline.strip() or item.quote.strip())
    ]
    activities = [
        {
            'name': item.name,
            'date': item.date,
            'city': item.city,
            'organizer': item.organizer,
            'role': item.role,
            'takeaway': item.takeaway,
            'verified': bool(item.verified),
        }
        for item in draft.activities
        if item.visibility in allowed and item.name.strip()
    ]

    beyond_payload: dict[str, Any] | None = None
    if draft.beyond_work.visibility in allowed:
        bw = draft.beyond_work
        candidate = {
            'persona_tags': [t for t in bw.persona_tags if t.strip()],
            'motto': bw.motto.strip(),
            'value_order': [
                {'name': v.name.strip(), 'keywords': v.keywords.strip()}
                for v in bw.value_order
                if v.name.strip()
            ],
            'traits': [
                {'title': tr.title.strip(), 'detail': tr.detail.strip()}
                for tr in bw.traits
                if tr.title.strip()
            ],
        }
        if candidate['persona_tags'] or candidate['motto'] or candidate['value_order'] or candidate['traits']:
            beyond_payload = candidate

    topics_payload: dict[str, list[str]] | None = None
    if draft.topics.visibility in allowed:
        t = {
            'open_to_talk': [s for s in draft.topics.open_to_talk if s.strip()],
            'can_help': [s for s in draft.topics.can_help if s.strip()],
            'not_interested': [s for s in draft.topics.not_interested if s.strip()],
        }
        if any(t.values()):
            topics_payload = t

    view = PublicCardView(
        handle=draft.handle,
        theme=draft.theme or 'editorial_light',
        view_scope='circle' if scope == 'circle' else 'public',
        identity=PublicIdentityView(
            display_name=ident.display_name,
            avatar_url=ident.avatar_url,
            domain_kicker=ident.domain_kicker,
            role_headline=ident.role_headline,
            tagline=ident.tagline,
            bio_paragraphs=[p.strip() for p in ident.bio_paragraphs if p.strip()],
            key_metrics=key_metrics,
            city=ident.city,
            now_focus=ident.now_focus,
            looking_for=ident.looking_for,
            social_links=social_links,
        ),
        specialties=specialties,
        experiences=experiences,
        opinions=opinions,
        activities=activities,
        beyond_work=beyond_payload,
        topics=topics_payload,
        published_version=int(draft.published_version or 0),
        updated_at=draft.updated_at,
    )
    return view.model_dump(mode='json')


def build_public_views(draft: IpCardDraft) -> tuple[dict[str, Any], dict[str, Any]]:
    """Project [draft] into stripped ``(public_view, circle_view)`` snapshots."""
    return _project_view(draft, scope='public'), _project_view(draft, scope='circle')

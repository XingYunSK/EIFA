"""Pydantic v2 models for the V1 Personal IP Card (Living Identity Card)."""

from __future__ import annotations

import secrets
from datetime import datetime, timezone
from typing import Any, Literal, Optional
from uuid import uuid4

from pydantic import BaseModel, Field, field_validator

Visibility = Literal['public', 'circle', 'private']
CardStatus = Literal['draft', 'published', 'unpublished']
SocialPlatform = Literal[
    'xiaohongshu',
    'douyin',
    'wechat',
    'x',
    'jike',
    'github',
    'website',
    'email',
    'other',
]
OpinionAngle = Literal[
    'counter_intuitive',
    'case_study',
    'pain_point',
    'playbook',
    'emotion_story',
    'insight',
]
ExperienceStatus = Literal['ongoing', 'past']
TargetBlock = Literal['specialties', 'experiences', 'opinions', 'activities']


def _new_item_id(prefix: str) -> str:
    return f'{prefix}_{uuid4().hex[:12]}'


def new_circle_token() -> str:
    return secrets.token_urlsafe(12)


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


class SocialLinkItem(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('soc'))
    platform: SocialPlatform = 'other'
    label: str = Field(default='', max_length=60)
    value: str = Field(default='', max_length=300)
    visibility: Visibility = 'public'


class IdentityBlock(BaseModel):
    display_name: str = Field(default='', max_length=80)
    avatar_url: str = Field(default='', max_length=500)
    tagline: str = Field(default='', max_length=160)
    tagline_candidates: list[str] = Field(default_factory=list, max_length=6)
    city: str = Field(default='', max_length=80)
    now_focus: str = Field(default='', max_length=240)
    looking_for: str = Field(default='', max_length=240)
    social_links: list[SocialLinkItem] = Field(default_factory=list, max_length=12)


class SpecialtyItem(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('spc'))
    title: str = Field(default='', max_length=80)
    proof: str = Field(default='', max_length=240)
    visibility: Visibility = 'public'
    locked_by_user: bool = False
    source_refs: list[dict[str, str]] = Field(default_factory=list, max_length=10)
    risk_flags: list[str] = Field(default_factory=list, max_length=10)


class ExperienceItem(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('exp'))
    title: str = Field(default='', max_length=100)
    role: str = Field(default='', max_length=80)
    period: str = Field(default='', max_length=60)
    summary: str = Field(default='', max_length=360)
    status: ExperienceStatus = 'ongoing'
    link: str = Field(default='', max_length=500)
    visibility: Visibility = 'public'
    locked_by_user: bool = False
    source_refs: list[dict[str, str]] = Field(default_factory=list, max_length=10)
    risk_flags: list[str] = Field(default_factory=list, max_length=10)


class OpinionItem(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('opn'))
    quote: str = Field(default='', max_length=280)
    note: str = Field(default='', max_length=240)
    angle: OpinionAngle = 'insight'
    visibility: Visibility = 'public'
    locked_by_user: bool = False
    source_refs: list[dict[str, str]] = Field(default_factory=list, max_length=10)
    risk_flags: list[str] = Field(default_factory=list, max_length=10)


class ActivityItem(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('act'))
    name: str = Field(default='', max_length=120)
    date: str = Field(default='', max_length=40)
    city: str = Field(default='', max_length=60)
    organizer: str = Field(default='', max_length=80)
    role: str = Field(default='参与者', max_length=40)
    takeaway: str = Field(default='', max_length=240)
    verified: bool = False
    organizer_id: Optional[str] = Field(default=None, max_length=120)
    visibility: Visibility = 'public'
    locked_by_user: bool = False
    source_refs: list[dict[str, str]] = Field(default_factory=list, max_length=10)
    risk_flags: list[str] = Field(default_factory=list, max_length=10)


class TopicsBlock(BaseModel):
    open_to_talk: list[str] = Field(default_factory=list, max_length=12)
    can_help: list[str] = Field(default_factory=list, max_length=12)
    not_interested: list[str] = Field(default_factory=list, max_length=12)
    visibility: Visibility = 'public'
    locked_by_user: bool = False


class InboxSuggestion(BaseModel):
    id: str = Field(default_factory=lambda: _new_item_id('sug'))
    target_block: TargetBlock
    item: dict[str, Any] = Field(default_factory=dict)
    reason: str = Field(default='', max_length=200)
    created_at: str = Field(default_factory=utc_now_iso)


class IpCardDraft(BaseModel):
    handle: str = Field(default='', max_length=32)
    theme: str = Field(default='editorial_light', max_length=32)
    status: CardStatus = 'draft'
    circle_token: str = Field(default_factory=new_circle_token, max_length=64)
    never_mention: list[str] = Field(default_factory=list, max_length=50)
    identity: IdentityBlock = Field(default_factory=IdentityBlock)
    specialties: list[SpecialtyItem] = Field(default_factory=list, max_length=12)
    experiences: list[ExperienceItem] = Field(default_factory=list, max_length=12)
    opinions: list[OpinionItem] = Field(default_factory=list, max_length=16)
    activities: list[ActivityItem] = Field(default_factory=list, max_length=20)
    topics: TopicsBlock = Field(default_factory=TopicsBlock)
    inbox_suggestions: list[InboxSuggestion] = Field(default_factory=list, max_length=20)
    published_version: int = 0
    published_handle: str = Field(default='', max_length=32)
    last_compiled_at: Optional[str] = None
    last_published_at: Optional[str] = None
    updated_at: str = Field(default_factory=utc_now_iso)

    @field_validator('never_mention', mode='before')
    @classmethod
    def _clean_never_mention(cls, value: Any) -> list[str]:
        if not isinstance(value, list):
            return []
        out: list[str] = []
        seen: set[str] = set()
        for raw in value:
            if not isinstance(raw, str):
                continue
            cleaned = raw.strip()
            if not cleaned:
                continue
            key = cleaned.casefold()
            if key in seen:
                continue
            seen.add(key)
            out.append(cleaned[:80])
        return out[:50]


class PublicIdentityView(BaseModel):
    display_name: str = ''
    avatar_url: str = ''
    tagline: str = ''
    city: str = ''
    now_focus: str = ''
    looking_for: str = ''
    social_links: list[dict[str, str]] = Field(default_factory=list)


class PublicCardView(BaseModel):
    """Strictly stripped snapshot exposed to unauthenticated H5 and JSON routes."""

    handle: str
    theme: str = 'editorial_light'
    view_scope: Literal['public', 'circle'] = 'public'
    identity: PublicIdentityView = Field(default_factory=PublicIdentityView)
    specialties: list[dict[str, Any]] = Field(default_factory=list)
    experiences: list[dict[str, Any]] = Field(default_factory=list)
    opinions: list[dict[str, Any]] = Field(default_factory=list)
    activities: list[dict[str, Any]] = Field(default_factory=list)
    topics: Optional[dict[str, list[str]]] = None
    published_version: int = 0
    updated_at: str = ''


class PrivacyViolation(BaseModel):
    field: str
    item_id: Optional[str] = None
    severity: Literal['block', 'warn']
    code: str
    message: str
    matched: str = ''


class IpCardGenerateRequest(BaseModel):
    mode: Literal['initial', 'refresh'] = 'initial'


class IpCardPatchRequest(BaseModel):
    handle: Optional[str] = Field(default=None, max_length=32)
    theme: Optional[str] = Field(default=None, max_length=32)
    never_mention: Optional[list[str]] = Field(default=None, max_length=50)
    identity: Optional[IdentityBlock] = None
    specialties: Optional[list[SpecialtyItem]] = Field(default=None, max_length=12)
    experiences: Optional[list[ExperienceItem]] = Field(default=None, max_length=12)
    opinions: Optional[list[OpinionItem]] = Field(default=None, max_length=16)
    activities: Optional[list[ActivityItem]] = Field(default=None, max_length=20)
    topics: Optional[TopicsBlock] = None


class IpCardPublishRequest(BaseModel):
    handle: Optional[str] = Field(default=None, max_length=32)
    allow_soft_warnings: bool = False


class IpCardInboxActionRequest(BaseModel):
    action: Literal['accept', 'dismiss']

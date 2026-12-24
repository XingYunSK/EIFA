import re
from datetime import datetime
from typing import Any, Optional

from pydantic import BaseModel, Field, field_validator


def _coerce_single_conversation_number(value: Any) -> int | None:
    """Accept int, single-element/multi-element list, or numeric string from LLMs."""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, (list, tuple)):
        for item in value:
            coerced = _coerce_single_conversation_number(item)
            if coerced is not None:
                return coerced
        return None
    if isinstance(value, str):
        match = re.search(r'\d+', value)
        return int(match.group(0)) if match else None
    return None


def _coerce_conversation_numbers(value: Any) -> list[int]:
    """Accept list of ints/strings, a single int, or a comma-separated string."""
    if value is None or isinstance(value, bool):
        return []
    if isinstance(value, int):
        return [value]
    if isinstance(value, str):
        return [int(x) for x in re.findall(r'\d+', value)]
    if isinstance(value, (list, tuple)):
        result: list[int] = []
        for item in value:
            coerced = _coerce_single_conversation_number(item)
            if coerced is not None:
                result.append(coerced)
        return result
    return []


class DailySummaryHighlight(BaseModel):
    topic: str
    emoji: str = ""
    summary: str
    conversation_numbers: list[int] = Field(default_factory=list)

    @field_validator('conversation_numbers', mode='before')
    @classmethod
    def _validate_conversation_numbers(cls, value: Any) -> list[int]:
        return _coerce_conversation_numbers(value)


class DailySummaryQuestion(BaseModel):
    question: str
    conversation_number: int | None = None

    @field_validator('conversation_number', mode='before')
    @classmethod
    def _validate_conversation_number(cls, value: Any) -> int | None:
        return _coerce_single_conversation_number(value)


class DailySummaryDecision(BaseModel):
    decision: str
    conversation_number: int | None = None

    @field_validator('conversation_number', mode='before')
    @classmethod
    def _validate_conversation_number(cls, value: Any) -> int | None:
        return _coerce_single_conversation_number(value)


class DailySummaryKnowledgeNugget(BaseModel):
    insight: str
    conversation_number: int | None = None

    @field_validator('conversation_number', mode='before')
    @classmethod
    def _validate_conversation_number(cls, value: Any) -> int | None:
        return _coerce_single_conversation_number(value)


class DailySummaryDayStatsPayload(BaseModel):
    total_conversations: int = 0
    total_duration_minutes: int = 0
    action_items_count: int = 0
    memories_created: int = 0
    action_items_created: int = 0
    watching_minutes: int = 0
    proactive_moments: int = 0
    memories_learned_count: Optional[int] = None
    summarized_conversations: Optional[int] = None
    watching_minutes_unit: str = 'minutes'
    watching_minutes_basis: Optional[str] = None
    watching_coverage: Optional[str] = None
    reported_device_watching_minutes: Optional[int] = None


class DailySummaryPayload(BaseModel):
    headline: str = "Your Day in Review"
    overview: str = ""
    day_emoji: str = "📅"
    highlights: list[DailySummaryHighlight] = Field(default_factory=list)
    unresolved_questions: list[DailySummaryQuestion] = Field(default_factory=list)
    decisions_made: list[DailySummaryDecision] = Field(default_factory=list)
    knowledge_nuggets: list[DailySummaryKnowledgeNugget] = Field(default_factory=list)
    stats: DailySummaryDayStatsPayload | None = None


class LearnedMemoryRef(BaseModel):
    """One memory the day actually produced, addressed by its canonical id.

    This is the identity `knowledge_nuggets` never had: a client can render a
    native review card and vote or correct through the existing memory
    endpoints. Review state (`user_review`, `edited`) is deliberately absent —
    clients read it live from the memory so a vote on one device shows on the
    other.
    """

    memory_id: str
    content: str
    category: str = ""
    captured_at: Optional[datetime] = None

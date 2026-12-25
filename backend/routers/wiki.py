"""API routes for the per-user encrypted LLM Wiki."""

from __future__ import annotations

from typing import Any, Callable, Optional, cast

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from database import wiki as wiki_db
from utils.executors import db_executor, llm_executor, run_blocking
from utils.other import endpoints as auth
from utils.wiki import compiler as wiki_compiler

router = APIRouter()
RateLimitFactory = Callable[[Any, str], Any]
with_rate_limit: RateLimitFactory = cast(RateLimitFactory, getattr(auth, 'with_rate_limit'))


class WikiCompileRequest(BaseModel):
    topic: str = Field(..., min_length=1, max_length=160)
    page_id: Optional[str] = Field(default=None, pattern=r'^wiki_[0-9a-f]{24}$')
    page_type: Optional[str] = Field(default=None, max_length=32)
    node_id: Optional[str] = Field(default=None, max_length=160)
    conversation_ids: Optional[list[str]] = Field(default=None, max_length=30)
    force: bool = Field(default=False)


class WikiDistillRequest(BaseModel):
    max_entity_pages: int = Field(default=2, ge=0, le=5)
    max_methodologies: int = Field(default=3, ge=0, le=8)


class WikiSyncConversationRequest(BaseModel):
    max_pages: int = Field(default=6, ge=1, le=8)
    force: bool = Field(default=False)


class WikiDeleteResponse(BaseModel):
    status: str


@router.get('/v1/wiki/pages', tags=['wiki'])
async def list_wiki_pages(
    page_type: Optional[str] = Query(default=None),
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    normalized_type = (
        wiki_compiler.normalize_wiki_page_type(page_type)
        if isinstance(page_type, str) and page_type.strip()
        else None
    )

    def _load() -> dict[str, Any]:
        pages = wiki_db.list_pages(uid, page_type=normalized_type)
        suggestions = wiki_compiler.suggest_wiki_topics(uid, limit=12)
        return {'pages': pages, 'suggestions': suggestions}

    return await run_blocking(db_executor, _load)


@router.get('/v1/wiki/pages/{page_id}', tags=['wiki'])
async def get_wiki_page(
    page_id: str,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    def _load() -> tuple[dict[str, Any] | None, list[dict[str, Any]]]:
        page = wiki_db.get_page(uid, page_id)
        if page is None:
            return None, []
        revisions = wiki_db.list_revisions(uid, page_id, limit=10)
        return page, revisions

    page, revisions = await run_blocking(db_executor, _load)
    if page is None:
        raise HTTPException(status_code=404, detail='wiki_page_not_found')
    return {**page, 'revisions': revisions}


@router.post('/v1/wiki/pages/compile', tags=['wiki'])
async def compile_wiki_page(
    body: WikiCompileRequest,
    uid: str = Depends(with_rate_limit(auth.get_current_user_uid, 'wiki:compile')),
) -> dict[str, Any]:
    try:
        page = await run_blocking(
            llm_executor,
            lambda: wiki_compiler.compile_topic_page(
                uid,
                body.topic,
                page_id=body.page_id,
                page_type=body.page_type,
                node_id=body.node_id,
                conversation_ids=body.conversation_ids,
                force=body.force,
            ),
        )
    except wiki_db.WikiPageChangedError as err:
        raise HTTPException(status_code=409, detail='wiki_page_changed') from err
    except ValueError as err:
        code = str(err)
        if code == 'empty_wiki_topic':
            raise HTTPException(status_code=400, detail='empty_wiki_topic') from err
        if code in ('wiki_page_not_found', 'no_wiki_evidence'):
            raise HTTPException(status_code=404, detail=code) from err
        raise HTTPException(status_code=502, detail='invalid_wiki_json') from err
    revisions = await run_blocking(db_executor, lambda: wiki_db.list_revisions(uid, page['id'], limit=10))
    return {**page, 'revisions': revisions}


@router.post('/v1/wiki/distill', tags=['wiki'])
async def distill_user_wiki(
    body: WikiDistillRequest,
    uid: str = Depends(with_rate_limit(auth.get_current_user_uid, 'wiki:distill')),
) -> dict[str, Any]:
    try:
        return await run_blocking(
            llm_executor,
            lambda: wiki_compiler.distill_wiki(
                uid,
                max_entity_pages=body.max_entity_pages,
                max_methodologies=body.max_methodologies,
            ),
        )
    except wiki_compiler.WikiDistillInProgressError as err:
        raise HTTPException(status_code=409, detail='wiki_distill_in_progress') from err


@router.post('/v1/wiki/conversations/{conversation_id}/sync', tags=['wiki'])
async def sync_conversation_wiki(
    conversation_id: str,
    body: WikiSyncConversationRequest,
    uid: str = Depends(with_rate_limit(auth.get_current_user_uid, 'wiki:compile')),
) -> dict[str, Any]:
    try:
        result = await run_blocking(
            llm_executor,
            lambda: wiki_compiler.sync_conversation_to_wiki(
                uid,
                conversation_id,
                max_pages=body.max_pages,
                force=body.force,
            ),
        )
    except wiki_db.WikiPageChangedError as err:
        raise HTTPException(status_code=409, detail='wiki_page_changed') from err
    except ValueError as err:
        code = str(err)
        if code in ('wiki_page_not_found', 'no_wiki_evidence'):
            raise HTTPException(status_code=404, detail=code) from err
        raise HTTPException(status_code=502, detail='invalid_wiki_json') from err

    primary = result.get('primary_page')
    if isinstance(primary, dict) and primary.get('id'):
        revisions = await run_blocking(db_executor, lambda: wiki_db.list_revisions(uid, primary['id'], limit=10))
        result = {**result, 'primary_page': {**primary, 'revisions': revisions}}
    return result


@router.delete('/v1/wiki/pages/{page_id}', tags=['wiki'], response_model=WikiDeleteResponse)
async def delete_wiki_page(
    page_id: str,
    uid: str = Depends(auth.get_current_user_uid),
) -> WikiDeleteResponse:
    deleted = await run_blocking(db_executor, lambda: wiki_db.delete_page(uid, page_id))
    if not deleted:
        raise HTTPException(status_code=404, detail='wiki_page_not_found')
    return WikiDeleteResponse(status='deleted')

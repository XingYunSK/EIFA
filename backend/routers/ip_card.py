"""API and public SSR routes for the V1 Personal IP Card."""

from __future__ import annotations

import hmac
import json
import os
from typing import Any, Callable, Optional, cast
from urllib.parse import urlsplit

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, JSONResponse
from fastapi.templating import Jinja2Templates

from database import ip_card as ip_card_db
from database import users as users_db
from models.ip_card import (
    ActivityItem,
    ExperienceItem,
    IdentityBlock,
    IpCardDraft,
    IpCardGenerateRequest,
    IpCardInboxActionRequest,
    IpCardPatchRequest,
    IpCardPublishRequest,
    OpinionItem,
    SpecialtyItem,
    new_circle_token,
)
from utils.executors import db_executor, llm_executor, run_blocking
from utils.ip_card import compiler as ip_card_compiler
from utils.ip_card.privacy import apply_risk_flags, build_public_views, scan_card_privacy
from utils.ip_card.qr import encode_qr_matrix, render_qr_svg
from utils.other import endpoints as auth

router = APIRouter()
RateLimitFactory = Callable[[Any, str], Any]
with_rate_limit: RateLimitFactory = cast(RateLimitFactory, getattr(auth, 'with_rate_limit'))

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
templates = Jinja2Templates(directory=os.path.join(BASE_DIR, 'templates'))

_PLATFORM_LABELS: dict[str, str] = {
    'xiaohongshu': '小红书',
    'douyin': '抖音',
    'wechat': '微信',
    'x': 'X',
    'jike': '即刻',
    'github': 'GitHub',
    'website': '主页',
    'email': '邮箱',
    'other': '链接',
}

_ANGLE_LABELS: dict[str, str] = {
    'counter_intuitive': '反共识',
    'case_study': '真实案例',
    'pain_point': '痛点洞察',
    'playbook': '实战心法',
    'emotion_story': '经历感悟',
    'insight': '观点',
}


def _public_base_url(request: Request) -> str:
    for env_key in ('IP_CARD_PUBLIC_BASE_URL', 'HOLLAMUSE_API_ORIGIN', 'BASE_API_URL'):
        configured = (os.getenv(env_key) or '').strip().rstrip('/')
        if configured:
            return configured
    storage_url = (os.getenv('HOLLAMUSE_STORAGE_BASE_URL') or '').strip()
    if storage_url:
        parsed = urlsplit(storage_url)
        if parsed.scheme and parsed.netloc:
            return f'{parsed.scheme}://{parsed.netloc}'
    fwd_proto = (request.headers.get('x-forwarded-proto') or '').split(',')[0].strip()
    fwd_host = (request.headers.get('x-forwarded-host') or request.headers.get('host') or '').split(',')[0].strip()
    if fwd_proto and fwd_host:
        return f'{fwd_proto}://{fwd_host}'.rstrip('/')
    return str(request.base_url).rstrip('/')


def _display_name_hint(uid: str) -> str:
    try:
        profile = users_db.get_user_profile(uid)
        if isinstance(profile, dict):
            return str(profile.get('name') or '').strip()[:80]
    except Exception:
        return ''
    return ''


def _decorate_draft(draft: IpCardDraft, base_url: str, *, exists: bool = True) -> dict[str, Any]:
    violations, risk_map = scan_card_privacy(draft)
    enriched = apply_risk_flags(draft, risk_map)
    handle = enriched.handle or 'me'
    public_url = f'{base_url}/u/{handle}'
    circle_url = f'{public_url}?pass={enriched.circle_token}'
    public_qr = encode_qr_matrix(public_url)
    circle_qr = encode_qr_matrix(circle_url)
    return {
        'exists': exists,
        'draft': enriched.model_dump(mode='json'),
        'public_url': public_url,
        'circle_url': circle_url,
        'public_qr_matrix': public_qr,
        'circle_qr_matrix': circle_qr,
        'privacy_violations': [v.model_dump(mode='json') for v in violations],
        'has_blockers': any(v.severity == 'block' for v in violations),
        'has_warnings': any(v.severity == 'warn' for v in violations),
    }


def _build_person_json_ld(view: dict[str, Any], page_url: str) -> str:
    ident = view.get('identity') if isinstance(view.get('identity'), dict) else {}
    knows = [
        str(s.get('title')).strip()
        for s in (view.get('specialties') or [])
        if isinstance(s, dict) and str(s.get('title') or '').strip()
    ]
    data: dict[str, Any] = {
        '@context': 'https://schema.org',
        '@type': 'Person',
        'name': ident.get('display_name') or view.get('handle') or '',
        'url': page_url,
        'description': ident.get('tagline') or (ident.get('bio_paragraphs') or [''])[0] or '',
    }
    if ident.get('role_headline'):
        data['jobTitle'] = ident['role_headline']
    if ident.get('avatar_url'):
        data['image'] = ident['avatar_url']
    if knows:
        data['knowsAbout'] = knows
    return json.dumps(data, ensure_ascii=False).replace('</', '<\\/')


def _load_or_shell(uid: str, *, display_name_hint: str = '') -> tuple[IpCardDraft, bool]:
    existing = ip_card_db.get_draft(uid)
    clean_hint = (display_name_hint or '').strip()[:80]
    if existing is not None:
        if clean_hint and not existing.identity.display_name.strip():
            existing = existing.model_copy(
                update={'identity': existing.identity.model_copy(update={'display_name': clean_hint})}
            )
        return existing, True
    name_hint = clean_hint or _display_name_hint(uid)
    shell = IpCardDraft(
        handle=ip_card_db.suggest_default_handle(uid, name_hint),
        identity=IdentityBlock(display_name=name_hint),
    )
    return shell, False


def _mark_edited_items_locked(existing: list[Any], incoming: list[Any]) -> list[Any]:
    existing_by_id = {item.id: item.model_dump(mode='json') for item in existing}
    out: list[Any] = []
    for item in incoming:
        if item.id not in existing_by_id or item.model_dump(mode='json') != existing_by_id[item.id]:
            out.append(item.model_copy(update={'locked_by_user': True}))
        else:
            out.append(item)
    return out


# ---------------------------------------------------------------------------
# Authenticated draft & publishing endpoints
# ---------------------------------------------------------------------------


@router.get('/v1/ip-card', tags=['ip-card'])
async def get_ip_card(
    request: Request,
    display_name_hint: Optional[str] = Query(default=None, max_length=80),
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _load() -> dict[str, Any]:
        draft, exists = _load_or_shell(uid, display_name_hint=display_name_hint or '')
        return _decorate_draft(draft, base_url, exists=exists)

    return await run_blocking(db_executor, _load)


@router.post('/v1/ip-card/generate', tags=['ip-card'])
async def generate_ip_card(
    request: Request,
    body: IpCardGenerateRequest,
    uid: str = Depends(with_rate_limit(auth.get_current_user_uid, 'ip_card:generate')),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _run() -> dict[str, Any]:
        hint = (body.display_name_hint or '').strip()[:80] or _display_name_hint(uid)
        draft = ip_card_compiler.generate_or_refresh_ip_card(
            uid,
            mode=body.mode,
            display_name_hint=hint,
        )
        return _decorate_draft(draft, base_url, exists=True)

    try:
        return await run_blocking(llm_executor, _run)
    except ValueError as err:
        if str(err) == 'no_ip_card_evidence':
            raise HTTPException(status_code=404, detail='no_ip_card_evidence') from err
        raise HTTPException(status_code=400, detail=str(err)) from err


@router.patch('/v1/ip-card', tags=['ip-card'])
async def patch_ip_card(
    request: Request,
    body: IpCardPatchRequest,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _update() -> dict[str, Any]:
        draft, _exists = _load_or_shell(uid)
        updates: dict[str, Any] = {}
        if body.handle is not None:
            updates['handle'] = ip_card_db.normalize_handle(body.handle)
        if body.theme is not None:
            updates['theme'] = body.theme.strip()[:32] or 'editorial_light'
        if body.never_mention is not None:
            updates['never_mention'] = body.never_mention
        if body.identity is not None:
            updates['identity'] = body.identity
        if body.specialties is not None:
            updates['specialties'] = _mark_edited_items_locked(draft.specialties, body.specialties)
        if body.experiences is not None:
            updates['experiences'] = _mark_edited_items_locked(draft.experiences, body.experiences)
        if body.opinions is not None:
            updates['opinions'] = _mark_edited_items_locked(draft.opinions, body.opinions)
        if body.activities is not None:
            updates['activities'] = _mark_edited_items_locked(draft.activities, body.activities)
        if body.beyond_work is not None:
            updates['beyond_work'] = body.beyond_work.model_copy(update={'locked_by_user': True})
        if body.topics is not None:
            updates['topics'] = body.topics.model_copy(update={'locked_by_user': True})

        updated = draft.model_copy(update=updates)
        _violations, risk_map = scan_card_privacy(updated)
        updated = apply_risk_flags(updated, risk_map)
        saved = ip_card_db.save_draft(uid, updated)
        return _decorate_draft(saved, base_url, exists=True)

    try:
        return await run_blocking(db_executor, _update)
    except ip_card_db.InvalidHandleError as err:
        raise HTTPException(status_code=400, detail=str(err)) from err


@router.post('/v1/ip-card/inbox/{suggestion_id}', tags=['ip-card'])
async def handle_ip_card_inbox_suggestion(
    request: Request,
    suggestion_id: str,
    body: IpCardInboxActionRequest,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _apply() -> dict[str, Any]:
        draft = ip_card_db.get_draft(uid)
        if draft is None:
            raise HTTPException(status_code=404, detail='ip_card_not_found')
        target = next((s for s in draft.inbox_suggestions if s.id == suggestion_id), None)
        if target is None:
            raise HTTPException(status_code=404, detail='suggestion_not_found')

        remaining = [s for s in draft.inbox_suggestions if s.id != suggestion_id]
        updates: dict[str, Any] = {'inbox_suggestions': remaining}
        if body.action == 'accept':
            if target.target_block == 'specialties':
                item = SpecialtyItem.model_validate({**target.item, 'locked_by_user': True})
                updates['specialties'] = [*draft.specialties, item]
            elif target.target_block == 'experiences':
                item = ExperienceItem.model_validate({**target.item, 'locked_by_user': True})
                updates['experiences'] = [*draft.experiences, item]
            elif target.target_block == 'opinions':
                item = OpinionItem.model_validate({**target.item, 'locked_by_user': True})
                updates['opinions'] = [*draft.opinions, item]
            elif target.target_block == 'activities':
                item = ActivityItem.model_validate({**target.item, 'locked_by_user': True})
                updates['activities'] = [*draft.activities, item]

        updated = draft.model_copy(update=updates)
        _violations, risk_map = scan_card_privacy(updated)
        updated = apply_risk_flags(updated, risk_map)
        saved = ip_card_db.save_draft(uid, updated)
        return _decorate_draft(saved, base_url, exists=True)

    return await run_blocking(db_executor, _apply)


@router.post('/v1/ip-card/publish', tags=['ip-card'])
async def publish_ip_card(
    request: Request,
    body: IpCardPublishRequest,
    uid: str = Depends(with_rate_limit(auth.get_current_user_uid, 'ip_card:publish')),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _publish() -> dict[str, Any]:
        draft, _exists = _load_or_shell(uid)
        desired_handle = body.handle if body.handle is not None else draft.handle
        clean_handle = ip_card_db.normalize_handle(desired_handle)
        candidate = draft.model_copy(update={'handle': clean_handle})

        violations, risk_map = scan_card_privacy(candidate)
        candidate = apply_risk_flags(candidate, risk_map)
        blockers = [v for v in violations if v.severity == 'block']
        warnings = [v for v in violations if v.severity == 'warn']
        if blockers:
            raise HTTPException(
                status_code=422,
                detail={
                    'code': 'privacy_blocked',
                    'violations': [v.model_dump(mode='json') for v in blockers],
                },
            )
        if warnings and not body.allow_soft_warnings:
            raise HTTPException(
                status_code=422,
                detail={
                    'code': 'privacy_warnings',
                    'violations': [v.model_dump(mode='json') for v in warnings],
                },
            )

        public_view, circle_view = build_public_views(candidate)
        published = ip_card_db.publish_snapshot(uid, candidate, public_view, circle_view)
        return _decorate_draft(published, base_url, exists=True)

    try:
        return await run_blocking(db_executor, _publish)
    except ip_card_db.InvalidHandleError as err:
        raise HTTPException(status_code=400, detail=str(err)) from err
    except ip_card_db.HandleTakenError as err:
        raise HTTPException(status_code=409, detail='handle_already_taken') from err


@router.post('/v1/ip-card/unpublish', tags=['ip-card'])
async def unpublish_ip_card(
    request: Request,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _unpublish() -> dict[str, Any]:
        draft, exists = _load_or_shell(uid)
        if not exists:
            raise HTTPException(status_code=404, detail='ip_card_not_found')
        updated = ip_card_db.unpublish_snapshot(uid, draft)
        return _decorate_draft(updated, base_url, exists=True)

    return await run_blocking(db_executor, _unpublish)


@router.post('/v1/ip-card/rotate-circle-token', tags=['ip-card'])
async def rotate_ip_card_circle_token(
    request: Request,
    uid: str = Depends(auth.get_current_user_uid),
) -> dict[str, Any]:
    base_url = _public_base_url(request)

    def _rotate() -> dict[str, Any]:
        draft, _exists = _load_or_shell(uid)
        new_token = new_circle_token()
        updated = draft.model_copy(update={'circle_token': new_token})
        saved = ip_card_db.save_draft(uid, updated)
        if saved.status == 'published' and saved.published_handle:
            ip_card_db.update_public_circle_token_hash(uid, saved.published_handle, new_token)
        return _decorate_draft(saved, base_url, exists=True)

    return await run_blocking(db_executor, _rotate)


# ---------------------------------------------------------------------------
# Public unauthenticated SSR & machine-readable JSON routes
# NOTE: /u/{handle}.json MUST stay registered before /u/{handle}.
# ---------------------------------------------------------------------------


@router.get(
    '/u/{handle}.json',
    tags=['ip-card-public'],
    dependencies=[Depends(auth.rate_limit_dependency('ip_card:public', requests_per_window=120, window_seconds=60))],
)
async def get_public_ip_card_json(handle: str) -> JSONResponse:
    snapshot = await run_blocking(db_executor, lambda: ip_card_db.get_public_snapshot(handle))
    if snapshot is None or not isinstance(snapshot.get('public_view'), dict):
        raise HTTPException(status_code=404, detail='ip_card_not_found')
    return JSONResponse(
        content=snapshot['public_view'],
        headers={'Cache-Control': 'public, max-age=60'},
    )


@router.get(
    '/u/{handle}',
    response_class=HTMLResponse,
    tags=['ip-card-public'],
    dependencies=[Depends(auth.rate_limit_dependency('ip_card:public', requests_per_window=120, window_seconds=60))],
)
async def render_public_ip_card_html(
    request: Request,
    handle: str,
    pass_token: Optional[str] = Query(default=None, alias='pass'),
) -> HTMLResponse:
    snapshot = await run_blocking(db_executor, lambda: ip_card_db.get_public_snapshot(handle))
    if snapshot is None or not isinstance(snapshot.get('public_view'), dict):
        return templates.TemplateResponse(
            request=request,
            name='ip_card.html',
            context={'not_found': True},
            status_code=404,
            headers={'Cache-Control': 'no-store'},
        )

    is_circle = False
    stored_hash = str(snapshot.get('circle_token_hash') or '')
    if pass_token and stored_hash:
        candidate_hash = ip_card_db.hash_circle_token(pass_token.strip())
        if hmac.compare_digest(candidate_hash, stored_hash):
            is_circle = True

    view = snapshot['circle_view'] if is_circle and isinstance(snapshot.get('circle_view'), dict) else snapshot['public_view']
    base_url = _public_base_url(request)
    clean_handle = str(snapshot.get('handle') or view.get('handle') or handle)
    page_url = f'{base_url}/u/{clean_handle}' + (f'?pass={pass_token.strip()}' if is_circle and pass_token else '')
    qr_svg = render_qr_svg(page_url, size_px=168, fg='#141413', bg='#FFFFFF')
    cache_control = 'private, no-store' if is_circle else 'public, max-age=60'

    return templates.TemplateResponse(
        request=request,
        name='ip_card.html',
        context={
            'not_found': False,
            'card': view,
            'page_url': page_url,
            'qr_svg': qr_svg,
            'json_ld': _build_person_json_ld(view, page_url),
            'platform_labels': _PLATFORM_LABELS,
            'angle_labels': _ANGLE_LABELS,
        },
        headers={'Cache-Control': cache_control},
    )

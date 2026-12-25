"""Hard-isolated dual-store Firestore persistence for Personal IP Cards.

Private drafts live encrypted under ``users/{uid}/ip_card/draft``.
Published read-only snapshots live separately under ``public_profile_cards/{handle}``
and physically omit ``uid``, ``source_refs``, ``never_mention``, ``risk_flags``,
``locked_by_user``, ``inbox_suggestions``, and raw ``circle_token``.
"""

from __future__ import annotations

import json
import re
import unicodedata
from datetime import datetime, timezone
from hashlib import sha256
from typing import Any

from google.cloud import firestore

from database._client import get_firestore_client, run_transactional
from models.ip_card import IpCardDraft, utc_now_iso
from utils import encryption

IP_CARD_SUBCOLLECTION = 'ip_card'
DRAFT_DOC_ID = 'draft'
PUBLIC_COLLECTION = 'public_profile_cards'

_HANDLE_RE = re.compile(r'^[a-z0-9][a-z0-9_-]{2,31}$')

RESERVED_HANDLES = frozenset(
    {
        'admin',
        'api',
        'u',
        'v1',
        'v2',
        'v3',
        'v4',
        'auth',
        'oauth',
        'mcp',
        'health',
        'ready',
        'metrics',
        'static',
        'hollamuse',
        'omi',
        'vocmuse',
        'login',
        'logout',
        'settings',
        'profile',
        'share',
        'docs',
        'openapi',
        'redoc',
        'favicon',
        'robots',
        'sitemap',
    }
)


class InvalidHandleError(ValueError):
    """Raised when a requested handle fails syntax or reserved-name checks."""


class HandleTakenError(RuntimeError):
    """Raised when a handle is already owned by another account."""


def _now() -> datetime:
    return datetime.now(timezone.utc)


def owner_uid_hash(uid: str) -> str:
    """Return a non-reversible ownership digest stored on public snapshots."""
    return sha256(f'ip_card_owner:{uid}'.encode('utf-8')).hexdigest()


def hash_circle_token(token: str) -> str:
    """Return SHA-256 hex digest for constant-time circle token verification."""
    return sha256(token.encode('utf-8')).hexdigest()


def normalize_handle(raw: str) -> str:
    """Normalize and validate a public handle, raising InvalidHandleError on failure."""
    normalized = unicodedata.normalize('NFKC', raw or '').strip().lower()
    if normalized.startswith('@'):
        normalized = normalized[1:].strip()
    if not _HANDLE_RE.fullmatch(normalized):
        raise InvalidHandleError('invalid_handle_format')
    if normalized in RESERVED_HANDLES:
        raise InvalidHandleError('reserved_handle')
    return normalized


def suggest_default_handle(uid: str, display_name: str = '') -> str:
    """Derive a valid, non-reserved fallback handle seed for a new draft."""
    ascii_name = ''.join(ch for ch in (display_name or '').lower() if ch.isascii() and (ch.isalnum() or ch in '-_'))
    ascii_name = ascii_name.strip('-_')[:14]
    suffix = sha256(f'ip_card_handle:{uid}'.encode('utf-8')).hexdigest()[:6]
    if ascii_name and ascii_name[0].isalnum():
        candidate = f'{ascii_name}_{suffix}'
    else:
        candidate = f'omi_{suffix}'
    candidate = candidate[:32]
    if candidate in RESERVED_HANDLES or not _HANDLE_RE.fullmatch(candidate):
        return f'u{suffix}01'
    return candidate


def _draft_ref(client: Any, uid: str) -> Any:
    return client.collection('users').document(uid).collection(IP_CARD_SUBCOLLECTION).document(DRAFT_DOC_ID)


def _public_ref(client: Any, handle: str) -> Any:
    return client.collection(PUBLIC_COLLECTION).document(handle)


def _decode_draft(uid: str, raw: dict[str, Any] | None) -> IpCardDraft | None:
    if not raw or not raw.get('encrypted_payload'):
        return None
    payload_str = encryption.decrypt(raw['encrypted_payload'], uid)
    payload = json.loads(payload_str)
    if not isinstance(payload, dict):
        return None
    return IpCardDraft.model_validate(payload)


def get_draft(uid: str, *, firestore_client: Any = None) -> IpCardDraft | None:
    """Fetch and decrypt the user's private IP card draft."""
    client = firestore_client or get_firestore_client()
    snap = _draft_ref(client, uid).get()
    if not snap.exists:
        return None
    return _decode_draft(uid, snap.to_dict())


def save_draft(uid: str, draft: IpCardDraft, *, firestore_client: Any = None) -> IpCardDraft:
    """Encrypt and persist the user's private IP card draft."""
    client = firestore_client or get_firestore_client()
    draft = draft.model_copy(update={'updated_at': utc_now_iso()})
    encoded = json.dumps(draft.model_dump(mode='json'), ensure_ascii=False)
    encrypted = encryption.encrypt(encoded, uid)
    _draft_ref(client, uid).set(
        {
            'encrypted_payload': encrypted,
            'handle': draft.handle,
            'status': draft.status,
            'published_version': int(draft.published_version),
            'updated_at': _now(),
        }
    )
    return draft


def get_public_snapshot(handle: str, *, firestore_client: Any = None) -> dict[str, Any] | None:
    """Fetch an unencrypted read-only public card snapshot by handle."""
    try:
        clean_handle = normalize_handle(handle)
    except InvalidHandleError:
        return None
    client = firestore_client or get_firestore_client()
    snap = _public_ref(client, clean_handle).get()
    if not snap.exists:
        return None
    data = snap.to_dict()
    if not isinstance(data, dict):
        return None
    return data


def publish_snapshot(
    uid: str,
    draft: IpCardDraft,
    public_view: dict[str, Any],
    circle_view: dict[str, Any],
    *,
    firestore_client: Any = None,
) -> IpCardDraft:
    """Transactionally claim/update the public snapshot and save the updated draft."""
    clean_handle = normalize_handle(draft.handle)
    old_handle = ''
    if draft.published_handle:
        try:
            old_handle = normalize_handle(draft.published_handle)
        except InvalidHandleError:
            old_handle = ''

    client = firestore_client or get_firestore_client()
    my_hash = owner_uid_hash(uid)
    target_ref = _public_ref(client, clean_handle)
    old_ref = _public_ref(client, old_handle) if old_handle and old_handle != clean_handle else None
    draft_ref = _draft_ref(client, uid)
    now_dt = _now()
    now_iso = now_dt.isoformat()
    next_version = int(draft.published_version or 0) + 1

    pub_copy = dict(public_view)
    pub_copy['handle'] = clean_handle
    pub_copy['published_version'] = next_version
    pub_copy['updated_at'] = now_iso

    circle_copy = dict(circle_view)
    circle_copy['handle'] = clean_handle
    circle_copy['published_version'] = next_version
    circle_copy['updated_at'] = now_iso

    updated_draft = draft.model_copy(
        update={
            'handle': clean_handle,
            'published_handle': clean_handle,
            'status': 'published',
            'published_version': next_version,
            'last_published_at': now_iso,
            'updated_at': now_iso,
        }
    )
    encoded_draft = json.dumps(updated_draft.model_dump(mode='json'), ensure_ascii=False)
    encrypted_draft = encryption.encrypt(encoded_draft, uid)

    @firestore.transactional
    def _txn(transaction: Any) -> None:
        target_snap = target_ref.get(transaction=transaction)
        if target_snap.exists:
            existing = target_snap.to_dict() or {}
            if existing.get('owner_uid_hash') != my_hash:
                raise HandleTakenError('handle_already_taken')

        old_owned = False
        if old_ref is not None:
            old_snap = old_ref.get(transaction=transaction)
            if old_snap.exists:
                old_data = old_snap.to_dict() or {}
                if old_data.get('owner_uid_hash') == my_hash:
                    old_owned = True

        transaction.set(
            target_ref,
            {
                'handle': clean_handle,
                'owner_uid_hash': my_hash,
                'circle_token_hash': hash_circle_token(updated_draft.circle_token),
                'public_view': pub_copy,
                'circle_view': circle_copy,
                'published_version': next_version,
                'updated_at': now_dt,
            },
        )
        if old_owned and old_ref is not None:
            transaction.delete(old_ref)
        transaction.set(
            draft_ref,
            {
                'encrypted_payload': encrypted_draft,
                'handle': clean_handle,
                'status': 'published',
                'published_version': next_version,
                'updated_at': now_dt,
            },
        )

    run_transactional(client, _txn)
    return updated_draft


def update_public_circle_token_hash(
    uid: str,
    handle: str,
    new_token: str,
    *,
    firestore_client: Any = None,
) -> bool:
    """Update only circle_token_hash on an owned published snapshot."""
    try:
        clean_handle = normalize_handle(handle)
    except InvalidHandleError:
        return False
    client = firestore_client or get_firestore_client()
    my_hash = owner_uid_hash(uid)
    ref = _public_ref(client, clean_handle)

    @firestore.transactional
    def _txn(transaction: Any) -> bool:
        snap = ref.get(transaction=transaction)
        if not snap.exists:
            return False
        data = snap.to_dict() or {}
        if data.get('owner_uid_hash') != my_hash:
            return False
        transaction.set(
            ref,
            {
                **data,
                'circle_token_hash': hash_circle_token(new_token),
                'updated_at': _now(),
            },
        )
        return True

    return bool(run_transactional(client, _txn))


def unpublish_snapshot(
    uid: str,
    draft: IpCardDraft,
    *,
    firestore_client: Any = None,
) -> IpCardDraft:
    """Delete any owned public snapshot and mark the encrypted draft unpublished."""
    handles: list[str] = []
    for candidate in (draft.published_handle, draft.handle):
        if not candidate:
            continue
        try:
            clean = normalize_handle(candidate)
        except InvalidHandleError:
            continue
        if clean not in handles:
            handles.append(clean)

    client = firestore_client or get_firestore_client()
    my_hash = owner_uid_hash(uid)
    draft_ref = _draft_ref(client, uid)
    now_dt = _now()
    now_iso = now_dt.isoformat()
    updated_draft = draft.model_copy(
        update={
            'status': 'unpublished',
            'updated_at': now_iso,
        }
    )
    encoded_draft = json.dumps(updated_draft.model_dump(mode='json'), ensure_ascii=False)
    encrypted_draft = encryption.encrypt(encoded_draft, uid)

    @firestore.transactional
    def _txn(transaction: Any) -> None:
        refs_to_delete: list[Any] = []
        for h in handles:
            ref = _public_ref(client, h)
            snap = ref.get(transaction=transaction)
            if snap.exists and (snap.to_dict() or {}).get('owner_uid_hash') == my_hash:
                refs_to_delete.append(ref)
        for ref in refs_to_delete:
            transaction.delete(ref)
        transaction.set(
            draft_ref,
            {
                'encrypted_payload': encrypted_draft,
                'handle': updated_draft.handle,
                'status': 'unpublished',
                'published_version': int(updated_draft.published_version),
                'updated_at': now_dt,
            },
        )

    run_transactional(client, _txn)
    return updated_draft

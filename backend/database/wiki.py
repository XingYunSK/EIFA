"""Encrypted Firestore persistence for per-user LLM Wiki pages and revision history."""

from __future__ import annotations

import json
import unicodedata
from datetime import datetime, timezone
from hashlib import sha256
from typing import Any

from google.cloud import firestore
from google.cloud.firestore_v1.base_query import FieldFilter

from database._client import get_firestore_client, run_transactional
from utils import encryption

WIKI_COLLECTION = 'wiki_pages'
WIKI_META_COLLECTION = 'wiki_meta'
REVISIONS_COLLECTION = 'revisions'
MAX_REVISIONS_STORED = 20


class WikiPageChangedError(RuntimeError):
    """The page changed after its evidence and citation numbers were read."""


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _normalize_title_key(title: str) -> str:
    normalized = unicodedata.normalize('NFKC', title).casefold()
    compact = ''.join(ch for ch in normalized if not ch.isspace() and unicodedata.category(ch)[0] != 'P')
    return compact or ' '.join(normalized.split())


def wiki_page_id(title: str) -> str:
    """Return a stable per-topic Firestore document ID based on normalized title."""
    key = _normalize_title_key(title)
    return 'wiki_' + sha256(key.encode('utf-8')).hexdigest()[:24]


def _pages_collection(client: Any, uid: str) -> Any:
    return client.collection('users').document(uid).collection(WIKI_COLLECTION)


def _page_ref(client: Any, uid: str, page_id: str) -> Any:
    return _pages_collection(client, uid).document(page_id)


def _serialize_dt(value: Any) -> str | None:
    if isinstance(value, datetime):
        return value.isoformat()
    if isinstance(value, str):
        return value
    return None


def _decode_page(uid: str, doc_id: str, raw: dict[str, Any] | None) -> dict[str, Any] | None:
    if not raw or not raw.get('encrypted_payload'):
        return None
    payload = json.loads(encryption.decrypt(raw['encrypted_payload'], uid))
    return {
        'id': doc_id,
        'title': payload.get('title', ''),
        'source_topic': payload.get('source_topic'),
        'page_type': raw.get('page_type') or payload.get('page_type') or 'entity',
        'summary': payload.get('summary', ''),
        'content_md': payload.get('content_md', ''),
        'key_facts': list(payload.get('key_facts') or []),
        'methodology_points': list(payload.get('methodology_points') or []),
        'change_note': payload.get('change_note', ''),
        'citations': list(payload.get('citations') or []),
        'citation_refs': list(payload.get('citation_refs') or []),
        'linked_node_ids': list(raw.get('linked_node_ids') or []),
        'source_count': int(raw.get('source_count') or 0),
        'version': int(raw.get('version') or 1),
        'compiler_version': int(payload.get('compiler_version') or 0),
        'evidence_digest': raw.get('evidence_digest'),
        'created_at': _serialize_dt(raw.get('created_at')),
        'updated_at': _serialize_dt(raw.get('updated_at')),
    }


def get_page(uid: str, page_id: str, *, firestore_client: Any = None) -> dict[str, Any] | None:
    """Fetch and decrypt a single Wiki page, or return None if absent."""
    client = firestore_client or get_firestore_client()
    snap = _page_ref(client, uid, page_id).get()
    if not snap.exists:
        return None
    return _decode_page(uid, snap.id, snap.to_dict())


def list_pages(
    uid: str,
    *,
    page_type: str | None = None,
    limit: int = 100,
    firestore_client: Any = None,
) -> list[dict[str, Any]]:
    """List decrypted Wiki pages sorted by updated_at descending."""
    client = firestore_client or get_firestore_client()
    query = _pages_collection(client, uid)
    if page_type:
        query = query.where(filter=FieldFilter('page_type', '==', page_type))
    rows: list[dict[str, Any]] = []
    for snap in query.limit(limit).stream():
        decoded = _decode_page(uid, snap.id, snap.to_dict())
        if decoded is not None:
            rows.append(decoded)
    rows.sort(
        key=lambda item: (
            item.get('page_type') == 'methodology',
            item.get('updated_at') or '',
            int(item.get('source_count') or 0),
        ),
        reverse=True,
    )
    return rows


def list_revisions(
    uid: str,
    page_id: str,
    *,
    limit: int = 10,
    firestore_client: Any = None,
) -> list[dict[str, Any]]:
    """List decrypted historical revisions for a Wiki page sorted by version descending."""
    client = firestore_client or get_firestore_client()
    revs_ref = _page_ref(client, uid, page_id).collection(REVISIONS_COLLECTION)
    rows: list[dict[str, Any]] = []
    for snap in revs_ref.limit(MAX_REVISIONS_STORED).stream():
        raw = snap.to_dict() or {}
        if not raw.get('encrypted_payload'):
            continue
        payload = json.loads(encryption.decrypt(raw['encrypted_payload'], uid))
        rows.append(
            {
                'version': int(raw.get('version') or 0),
                'change_note': payload.get('change_note', ''),
                'summary': payload.get('summary', ''),
                'updated_at': _serialize_dt(raw.get('updated_at')),
            }
        )
    rows.sort(key=lambda item: item['version'], reverse=True)
    return rows[:limit]


def save_page(
    uid: str,
    page_id: str,
    payload: dict[str, Any],
    *,
    page_type: str,
    linked_node_ids: list[str],
    source_count: int,
    evidence_digest: str | None = None,
    expected_version: int | None = None,
    firestore_client: Any = None,
) -> dict[str, Any]:
    """Transactionally save a Wiki page and snapshot any previous version to revisions."""
    client = firestore_client or get_firestore_client()
    ref = _page_ref(client, uid, page_id)
    now = _now()
    encrypted = encryption.encrypt(json.dumps(payload, ensure_ascii=False), uid)

    @firestore.transactional
    def _write(transaction: Any) -> dict[str, Any]:
        snap = ref.get(transaction=transaction)
        existing = snap.to_dict() if snap.exists else None
        current_version = int(existing.get('version') or 1) if existing and existing.get('encrypted_payload') else 0
        if expected_version is not None and current_version != expected_version:
            raise WikiPageChangedError('wiki_page_changed')
        if existing and existing.get('encrypted_payload'):
            prev_version = current_version
            next_version = prev_version + 1
            created_at = existing.get('created_at') or now
            rev_ref = ref.collection(REVISIONS_COLLECTION).document(str(prev_version))
            transaction.set(
                rev_ref,
                {
                    'version': prev_version,
                    'encrypted_payload': existing['encrypted_payload'],
                    'updated_at': existing.get('updated_at') or now,
                },
            )
        else:
            next_version = 1
            created_at = now

        doc_data = {
            'page_type': page_type,
            'linked_node_ids': sorted(set(linked_node_ids)),
            'source_count': int(source_count),
            'version': next_version,
            'encrypted_payload': encrypted,
            'created_at': created_at,
            'updated_at': now,
        }
        if evidence_digest is not None:
            doc_data['evidence_digest'] = evidence_digest
        transaction.set(ref, doc_data)
        return doc_data

    written = run_transactional(client, _write)
    decoded = _decode_page(uid, page_id, written)
    assert decoded is not None
    return decoded


def delete_page(uid: str, page_id: str, *, firestore_client: Any = None) -> bool:
    """Delete a Wiki page and its stored revision snapshots."""
    client = firestore_client or get_firestore_client()
    ref = _page_ref(client, uid, page_id)
    snap = ref.get()
    if not snap.exists:
        return False
    for rev in ref.collection(REVISIONS_COLLECTION).stream():
        rev.reference.delete()
    ref.delete()
    return True


def _distill_state_ref(client: Any, uid: str) -> Any:
    return client.collection('users').document(uid).collection(WIKI_META_COLLECTION).document('distill_state')


def get_distill_state(uid: str, *, firestore_client: Any = None) -> dict[str, Any]:
    """Read non-PII distillation state (e.g. last scanned recordings digest)."""
    client = firestore_client or get_firestore_client()
    snap = _distill_state_ref(client, uid).get()
    if not snap.exists:
        return {}
    return dict(snap.to_dict() or {})


def save_distill_state(uid: str, state: dict[str, Any], *, firestore_client: Any = None) -> None:
    """Persist non-PII distillation state."""
    client = firestore_client or get_firestore_client()
    _distill_state_ref(client, uid).set({**state, 'updated_at': _now()}, merge=True)

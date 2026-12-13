"""Firestore persistence for ES100 hardware device ownership and transfer."""

from __future__ import annotations

from datetime import datetime, timezone
import re
from typing import Any

from google.cloud import firestore
from google.cloud.firestore_v1 import FieldFilter

from database._client import get_firestore_client, run_transactional

COLLECTION = 'es100_devices'
_SAFE_ID_RE = re.compile(r'^[a-z0-9_-]{4,128}$')
_MAC_HEX_RE = re.compile(r'^([0-9a-f]{2}[:\-]?){5}[0-9a-f]{2}$')


class Es100BoundToOtherAccountError(PermissionError):
    """Raised when attempting to claim or unbind an ES100 owned by another account."""

    def __init__(self, hardware_id: str) -> None:
        self.hardware_id = hardware_id
        super().__init__('bound_to_other_account')


class Es100WipeRequiredError(ValueError):
    """Raised when force_transfer is requested without confirming hardware recordings were wiped."""


def normalize_hardware_id(raw: str) -> str:
    """Normalize Bluetooth MAC or peripheral identifier into a stable key."""
    cleaned = (raw or '').strip().lower()
    if _MAC_HEX_RE.match(cleaned):
        cleaned = cleaned.replace(':', '').replace('-', '')
    else:
        cleaned = re.sub(r'[^a-z0-9_-]', '', cleaned)
    if not _SAFE_ID_RE.match(cleaned):
        raise ValueError('invalid_hardware_id')
    return cleaned


def _doc_ref(client: Any, hardware_id: str) -> Any:
    return client.collection(COLLECTION).document(f'es100_{hardware_id}')


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _public_device_record(hardware_id: str, data: dict[str, Any]) -> dict[str, Any]:
    bound_at = data.get('bound_at')
    updated_at = data.get('updated_at')
    return {
        'hardware_id': hardware_id,
        'local_device_id': data.get('local_device_id'),
        'bound_at': bound_at.isoformat() if isinstance(bound_at, datetime) else bound_at,
        'updated_at': updated_at.isoformat() if isinstance(updated_at, datetime) else updated_at,
    }


def get_device_status(uid: str, raw_hardware_id: str, *, firestore_client: Any = None) -> dict[str, Any]:
    hardware_id = normalize_hardware_id(raw_hardware_id)
    client = firestore_client if firestore_client is not None else get_firestore_client()
    snapshot = _doc_ref(client, hardware_id).get()
    data = (snapshot.to_dict() or {}) if snapshot.exists else {}
    owner = data.get('owner_uid')
    if not isinstance(owner, str) or not owner:
        status = 'unbound'
    elif owner == uid:
        status = 'owned'
    else:
        status = 'bound_to_other'
    return {'hardware_id': hardware_id, 'status': status}


def list_user_devices(uid: str, *, firestore_client: Any = None) -> list[dict[str, Any]]:
    if not uid:
        return []
    client = firestore_client if firestore_client is not None else get_firestore_client()
    collection = client.collection(COLLECTION)
    try:
        docs = collection.where(filter=FieldFilter('owner_uid', '==', uid)).stream()
    except TypeError:
        docs = collection.where('owner_uid', '==', uid).stream()
    devices: list[dict[str, Any]] = []
    for doc in docs:
        data = doc.to_dict() or {}
        hardware_id = data.get('hardware_id') or doc.id.removeprefix('es100_')
        devices.append(_public_device_record(hardware_id, data))
    return devices


@firestore.transactional
def _claim_in_tx(
    transaction: Any,
    ref: Any,
    uid: str,
    hardware_id: str,
    force_transfer: bool,
    wiped_recordings: bool,
    local_device_id: str | None,
) -> dict[str, Any]:
    snapshot = ref.get(transaction=transaction)
    existing = (snapshot.to_dict() or {}) if snapshot.exists else {}
    existing_owner = existing.get('owner_uid')
    transferred = bool(isinstance(existing_owner, str) and existing_owner and existing_owner != uid)

    if transferred and not force_transfer:
        raise Es100BoundToOtherAccountError(hardware_id)

    now = _utc_now()
    payload: dict[str, Any] = {
        'hardware_id': hardware_id,
        'owner_uid': uid,
        'bound_at': now if (transferred or not existing.get('bound_at')) else existing['bound_at'],
        'updated_at': now,
        'unbound_at': None,
    }
    if wiped_recordings or transferred:
        payload['last_wiped_at'] = now
    elif existing.get('last_wiped_at') is not None:
        payload['last_wiped_at'] = existing['last_wiped_at']

    if local_device_id:
        payload['local_device_id'] = local_device_id
    elif existing.get('local_device_id') and not transferred:
        payload['local_device_id'] = existing['local_device_id']

    transaction.set(ref, payload, merge=True)
    return {
        'hardware_id': hardware_id,
        'bound': True,
        'transferred': transferred,
    }


def claim_device(
    uid: str,
    raw_hardware_id: str,
    *,
    force_transfer: bool = False,
    wiped_recordings: bool = False,
    local_device_id: str | None = None,
    firestore_client: Any = None,
) -> dict[str, Any]:
    if not uid:
        raise ValueError('uid_required')
    hardware_id = normalize_hardware_id(raw_hardware_id)
    if force_transfer and not wiped_recordings:
        raise Es100WipeRequiredError('wipe_required_before_transfer')
    cleaned_local_id = (local_device_id or '').strip()[:128] or None
    client = firestore_client if firestore_client is not None else get_firestore_client()
    return run_transactional(
        client,
        _claim_in_tx,
        _doc_ref(client, hardware_id),
        uid,
        hardware_id,
        force_transfer,
        wiped_recordings,
        cleaned_local_id,
    )


@firestore.transactional
def _unbind_in_tx(transaction: Any, ref: Any, uid: str, hardware_id: str) -> dict[str, Any]:
    snapshot = ref.get(transaction=transaction)
    if not snapshot.exists:
        return {'hardware_id': hardware_id, 'unbound': True}
    existing = snapshot.to_dict() or {}
    existing_owner = existing.get('owner_uid')
    if not isinstance(existing_owner, str) or not existing_owner:
        return {'hardware_id': hardware_id, 'unbound': True}
    if existing_owner != uid:
        raise Es100BoundToOtherAccountError(hardware_id)

    now = _utc_now()
    transaction.set(
        ref,
        {
            'hardware_id': hardware_id,
            'owner_uid': None,
            'local_device_id': None,
            'updated_at': now,
            'unbound_at': now,
        },
        merge=True,
    )
    return {'hardware_id': hardware_id, 'unbound': True}


def unbind_device(uid: str, raw_hardware_id: str, *, firestore_client: Any = None) -> dict[str, Any]:
    if not uid:
        raise ValueError('uid_required')
    hardware_id = normalize_hardware_id(raw_hardware_id)
    client = firestore_client if firestore_client is not None else get_firestore_client()
    return run_transactional(client, _unbind_in_tx, _doc_ref(client, hardware_id), uid, hardware_id)

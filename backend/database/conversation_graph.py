"""Durable, source-owned receipts for the existing mobile Knowledge Graph."""

from datetime import datetime, timedelta, timezone
from uuid import uuid4

from google.cloud import firestore
from google.cloud.firestore_v1.base_query import FieldFilter

from database import conversations
from database._client import get_firestore_client, run_transactional
from database.required_intake_fence import assert_account_active

COLLECTION = 'recording_graph_jobs'
PROCESSING_INPUT = '_knowledge_graph_processing_input'
DUE = 'due_at'
TOUCHED = 'touched_at'
LEASE = timedelta(minutes=10)
SOURCE_FIELDS = (
    'transcript_segments',
    'transcript_segments_compressed',
    'has_transcript_corrections',
    'transcript_correction_overlay',
    'transcript_revision',
)
ACCESS_FIELDS = (
    'status',
    'deleted',
    'discarded',
    'is_locked',
    'dream_duplicate_of',
    'terminal_no_derived_effects',
    'sync_bridge_pending',
    'relevance_decision',
    'sync_relevance_user_kept',
    'has_photos',
    'user_title',
    'starred',
    'folder_user_set',
)


def _now():
    return datetime.now(timezone.utc)


def _source_ref(client, uid, conversation_id):
    return (
        client.collection('users')
        .document(uid)
        .collection(conversations.conversations_collection)
        .document(conversation_id)
    )


def eligible(raw):
    return (
        conversations.is_visible_conversation(raw)
        and not raw.get('is_locked')
        and raw.get('status') in (None, 'completed')
        and not raw.get('terminal_no_derived_effects')
    )


def assert_processing_allowed(uid):
    assert_account_active(uid, None, get_firestore_client())


def _queued(uid, input_digest):
    now = _now()
    return {
        'owner_uid': uid,
        'status': 'queued',
        'worker_id': None,
        'input_digest': input_digest,
        TOUCHED: now,
        DUE: now,
    }


def prepare_processing_write(transaction, source_ref, write_data, existing):
    """Read the prior receipt before the surrounding lifecycle transaction writes."""
    digest = write_data.pop(PROCESSING_INPUT, None)
    if not digest or not eligible({**existing, **write_data}):
        return None
    ref = source_ref.collection(COLLECTION).document('graph')
    receipt = ref.get(transaction=transaction).to_dict() or {}
    if receipt.get('input_digest') == digest:
        return None
    return ref, _queued(source_ref.parent.parent.id, digest)


def stage_processing_write(transaction, pending):
    if pending is not None:
        ref, data = pending
        transaction.set(ref, data, merge=True)


def enqueue(uid, conversation_id, *, force=False, input_digest=None):
    client = get_firestore_client()
    source = _source_ref(client, uid, conversation_id)
    ref = source.collection(COLLECTION).document('graph')

    @firestore.transactional
    def write(transaction):
        if not eligible(source.get(transaction=transaction, field_paths=ACCESS_FIELDS).to_dict()):
            return None
        receipt = ref.get(transaction=transaction).to_dict() or {}
        if force and receipt.get('status') in ('queued', 'processing'):
            return receipt
        if not force and (not input_digest or receipt.get('input_digest') == input_digest):
            return receipt
        fields = _queued(uid, input_digest if input_digest is not None else receipt.get('input_digest'))
        transaction.set(ref, fields, merge=True)
        return fields

    return run_transactional(client, write)


def renew(ref, worker_id):
    client = get_firestore_client()

    @firestore.transactional
    def write(transaction):
        raw = ref.parent.parent.get(transaction=transaction, field_paths=ACCESS_FIELDS).to_dict()
        receipt = ref.get(transaction=transaction).to_dict() or {}
        if not eligible(raw) or receipt.get('worker_id') != worker_id:
            return False
        transaction.update(ref, {DUE: _now() + LEASE})
        return True

    return run_transactional(client, write)


def get_receipt(uid, conversation_id):
    source = _source_ref(get_firestore_client(), uid, conversation_id)
    if not eligible(source.get(field_paths=ACCESS_FIELDS).to_dict()):
        return None
    return source.collection(COLLECTION).document('graph').get(field_paths=['status']).to_dict() or {
        'status': 'not_started'
    }


def list_receipts(uid, limit):
    client = get_firestore_client()
    snapshots = list(
        client.collection_group(COLLECTION)
        .where(filter=FieldFilter('owner_uid', '==', uid))
        .order_by(TOUCHED, direction=firestore.Query.DESCENDING)
        .limit(limit)
        .stream()
    )
    owned = [row for row in snapshots if row.reference.path.startswith(f'users/{uid}/conversations/')]
    sources = client.get_all([row.reference.parent.parent for row in owned], field_paths=ACCESS_FIELDS) if owned else []
    visible = {source.reference.path for source in sources if eligible(source.to_dict())}
    return [row for row in owned if row.reference.parent.parent.path in visible], len(snapshots) == limit


def due_refs(limit):
    query = get_firestore_client().collection_group(COLLECTION)
    return [
        snapshot.reference
        for snapshot in query.where(filter=FieldFilter(DUE, '<=', _now()))
        .order_by(DUE)
        .select([DUE])
        .limit(limit)
        .stream()
        if len(snapshot.reference.path.split('/')) == 6 and snapshot.reference.path.startswith('users/')
    ]


def claim(ref):
    client = get_firestore_client()

    @firestore.transactional
    def write(transaction):
        receipt = ref.get(transaction=transaction).to_dict()
        if not receipt or DUE not in receipt or receipt[DUE] > _now():
            return None
        raw = ref.parent.parent.get(transaction=transaction).to_dict()
        if not eligible(raw):
            if not raw or raw.get('deleted'):
                transaction.delete(ref)
            else:
                transaction.update(ref, {'status': 'failed', 'worker_id': None, DUE: firestore.DELETE_FIELD})
            return None
        worker_id = uuid4().hex
        transaction.update(ref, {'status': 'processing', 'worker_id': worker_id, DUE: _now() + LEASE})
        return raw, worker_id

    return run_transactional(client, write)


def finish(ref, baseline, worker_id, *, status, projection=None):
    client = get_firestore_client()

    @firestore.transactional
    def write(transaction):
        receipt = ref.get(transaction=transaction).to_dict() or {}
        if receipt.get('worker_id') != worker_id:
            return
        raw = ref.parent.parent.get(transaction=transaction).to_dict()
        if not raw or raw.get('deleted'):
            transaction.delete(ref)
            return
        if not eligible(raw):
            transaction.update(ref, {'status': 'failed', 'worker_id': None, DUE: firestore.DELETE_FIELD})
            return
        if any(raw.get(field) != baseline.get(field) for field in SOURCE_FIELDS):
            transaction.update(ref, {'status': 'queued', 'worker_id': None, DUE: _now()})
            return
        fields = {'status': status, 'worker_id': None, DUE: firestore.DELETE_FIELD}
        if projection is not None:
            fields['projection'] = projection
        transaction.update(ref, fields)

    run_transactional(client, write)

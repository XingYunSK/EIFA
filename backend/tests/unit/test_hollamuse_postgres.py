"""Exercise the document transport against a disposable PostgreSQL database."""

import os
from datetime import datetime, timezone
from uuid import uuid4

import pytest


@pytest.fixture
def client(monkeypatch):
    if not os.getenv('HOLLAMUSE_TEST_DSN'):
        pytest.skip('requires disposable PostgreSQL')
    from database.hollamuse_postgres import postgres_client

    monkeypatch.setenv('HOLLAMUSE_DATABASE_DSN', os.environ['HOLLAMUSE_TEST_DSN'])
    return postgres_client()


def test_typed_documents_paging_and_rollback(client):
    from google.api_core.exceptions import AlreadyExists
    from google.cloud import firestore

    collection = client.collection('checks').document(uuid4().hex).collection('items')
    first, second = collection.document('a'), collection.document('b')
    try:
        now = datetime.now(timezone.utc)
        first.set({'n': 1, 'date': now, 'obj': {'value': 3}, 'data': b'abc', 'empty': None})
        first.update({'obj.value': firestore.Increment(3), 'tags': firestore.ArrayUnion(['test'])})
        snapshot = first.get()
        assert snapshot.get('date') == now
        assert snapshot.get('data') == b'abc'
        assert snapshot.get('obj.value') == 6
        second.set({'n': 2})
        page = collection.order_by('n').start_after(snapshot).limit(1)
        assert [doc.id for doc in page.stream()] == ['b']
        assert collection.count().get()[0][0].value == 2
        assert collection.sum('n').get()[0][0].value == 3
        batch = client.batch()
        batch.delete(second)
        batch.create(first, {'n': 3})
        with pytest.raises(AlreadyExists):
            batch.commit()
        assert second.get().exists
    finally:
        first.delete()
        second.delete()


def test_recording_retry_and_owner_isolation(client):
    from database import recording_sessions as sessions

    uid, session, conversation = (uuid4().hex for _ in range(3))
    try:
        result = sessions.create_or_get_recording_session(uid, session, conversation, firestore_client=client)
        assert result['conversation_id'] == conversation
        assert sessions.renew_recording_session_lease(uid, session, conversation, firestore_client=client)
        retry = sessions.create_or_get_recording_session(uid, session, 'other', firestore_client=client)
        assert retry['mapping_conflict'] and retry['conversation_id'] == conversation
        assert sessions.get_recording_session('other', session, firestore_client=client) is None
    finally:
        owner = client.collection('users').document(uid)
        owner.collection(sessions.RECORDING_SESSIONS_COLLECTION).document(session).delete()

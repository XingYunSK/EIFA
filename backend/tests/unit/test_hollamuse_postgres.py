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


def test_wiki_revisions_and_graph_queue_on_postgres(client, monkeypatch):
    from database import conversation_graph as graph, wiki

    uid, cid = uuid4().hex, uuid4().hex
    monkeypatch.setattr(graph, 'get_firestore_client', lambda: client)
    page_id = wiki.wiki_page_id('Meeting notes')
    source = graph._source_ref(client, uid, cid)
    try:
        for version in (1, 2):
            saved = wiki.save_page(
                uid,
                page_id,
                {'title': 'Meeting notes', 'summary': str(version)},
                page_type='entity',
                linked_node_ids=['entity'],
                source_count=1,
                expected_version=version - 1,
                firestore_client=client,
            )
            assert saved['version'] == version
        assert wiki.get_page(uid, page_id, firestore_client=client)['summary'] == '2'
        assert wiki.get_page('other', page_id, firestore_client=client) is None
        assert wiki.list_revisions(uid, page_id, firestore_client=client)[0]['version'] == 1
        source.set({'id': cid, 'status': 'completed', 'discarded': False, 'deleted': False})
        assert graph.enqueue(uid, cid, input_digest='digest')['status'] == 'queued'
        assert graph.get_receipt(uid, cid)['status'] == 'queued'
        assert any(ref.parent.parent.path == source.path for ref in graph.due_refs(100))
    finally:
        source.collection(graph.COLLECTION).document('graph').delete()
        source.delete()
        wiki.delete_page(uid, page_id, firestore_client=client)

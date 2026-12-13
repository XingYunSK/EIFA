"""Unit tests for ES100 hardware ownership, wipe-before-transfer, and unbinding."""

from __future__ import annotations

from fastapi import FastAPI
from fastapi.testclient import TestClient

from database import es100_devices as es100_db
from routers import es100_devices as es100_router
from utils.other import endpoints as auth


class _FakeSnapshot:
    def __init__(self, doc_id: str, data: dict | None):
        self.id = doc_id
        self._data = dict(data) if data is not None else None
        self.exists = data is not None

    def to_dict(self):
        return dict(self._data) if self._data is not None else None


class _FakeDocRef:
    def __init__(self, doc_id: str, store: dict[str, dict]):
        self.id = doc_id
        self._store = store

    def get(self, transaction=None):
        return _FakeSnapshot(self.id, self._store.get(self.id))


class _FakeQuery:
    def __init__(self, store: dict[str, dict], field: str, value: str):
        self._store = store
        self._field = field
        self._value = value

    def stream(self):
        return [_FakeSnapshot(doc_id, data) for doc_id, data in self._store.items() if data.get(self._field) == self._value]


class _FakeCollection:
    def __init__(self, store: dict[str, dict]):
        self._store = store

    def document(self, doc_id: str):
        return _FakeDocRef(doc_id, self._store)

    def where(self, *args, filter=None):
        if filter is not None:
            return _FakeQuery(self._store, filter.field_path, filter.value)
        field, _, value = args
        return _FakeQuery(self._store, field, value)


class _FakeTransaction:
    def __init__(self, store: dict[str, dict]):
        self._store = store
        self._writes: list[tuple[str, dict, bool]] = []
        self._read_only = False
        self._max_attempts = 1
        self._id = None

    def set(self, ref: _FakeDocRef, data: dict, merge: bool = False):
        self._writes.append((ref.id, dict(data), merge))

    def _begin(self, retry_id=None):
        self._id = retry_id or 'tx-1'
        self._writes = []

    def _commit(self):
        for doc_id, data, merge in self._writes:
            if merge and doc_id in self._store:
                merged = dict(self._store[doc_id])
                merged.update(data)
                self._store[doc_id] = merged
            else:
                self._store[doc_id] = dict(data)

    def _rollback(self):
        self._id = None

    def _clean_up(self):
        self._id = None


class _FakeFirestore:
    def __init__(self):
        self.collections: dict[str, dict[str, dict]] = {}

    def collection(self, name: str):
        return _FakeCollection(self.collections.setdefault(name, {}))

    def transaction(self):
        return _FakeTransaction(self.collections.setdefault(es100_db.COLLECTION, {}))


def _make_client(monkeypatch):
    fake_db = _FakeFirestore()
    monkeypatch.setattr(es100_db, 'get_firestore_client', lambda: fake_db)

    current_uid = {'value': 'user-a'}
    app = FastAPI()
    app.include_router(es100_router.router)
    app.dependency_overrides[auth.get_current_user_uid] = lambda: current_uid['value']
    return TestClient(app), current_uid, fake_db


def test_claim_conflict_wipe_transfer_and_unbind(monkeypatch):
    client, current_uid, fake_db = _make_client(monkeypatch)

    # 1. User A claims using colonized uppercase MAC
    resp = client.post(
        '/v1/es100/devices/15:2A:35:4B:5E:66/claim',
        json={'force_transfer': False, 'wiped_recordings': False, 'local_device_id': 'ios-uuid-a'},
    )
    assert resp.status_code == 200
    assert resp.json() == {'hardware_id': '152a354b5e66', 'bound': True, 'transferred': False}

    # 2. User A lists and queries status using raw hex MAC
    list_resp = client.get('/v1/es100/devices')
    assert list_resp.status_code == 200
    assert [d['hardware_id'] for d in list_resp.json()['devices']] == ['152a354b5e66']

    status_a = client.get('/v1/es100/devices/152a354b5e66')
    assert status_a.status_code == 200
    assert status_a.json() == {'hardware_id': '152a354b5e66', 'status': 'owned'}

    # 3. Switch to User B: status shows bound_to_other without leaking User A uid
    current_uid['value'] = 'user-b'
    status_b = client.get('/v1/es100/devices/152a354b5e66')
    assert status_b.status_code == 200
    assert status_b.json() == {'hardware_id': '152a354b5e66', 'status': 'bound_to_other'}

    # 4. User B claim without force_transfer returns 409 conflict
    conflict = client.post(
        '/v1/es100/devices/152a354b5e66/claim',
        json={'force_transfer': False, 'wiped_recordings': False},
    )
    assert conflict.status_code == 409
    assert conflict.json()['detail']['code'] == 'bound_to_other_account'

    # 5. User B cannot force_transfer without confirming recordings were wiped
    unwiped = client.post(
        '/v1/es100/devices/152a354b5e66/claim',
        json={'force_transfer': True, 'wiped_recordings': False},
    )
    assert unwiped.status_code == 400
    assert unwiped.json()['detail']['code'] == 'wipe_required_before_transfer'

    # 6. User B cannot unbind User A's device remotely
    bad_unbind = client.post('/v1/es100/devices/152a354b5e66/unbind')
    assert bad_unbind.status_code == 409

    # 7. User B force transfers AFTER wiping recordings
    transferred = client.post(
        '/v1/es100/devices/152a354b5e66/claim',
        json={'force_transfer': True, 'wiped_recordings': True, 'local_device_id': 'ios-uuid-b'},
    )
    assert transferred.status_code == 200
    assert transferred.json() == {'hardware_id': '152a354b5e66', 'bound': True, 'transferred': True}
    saved = fake_db.collections[es100_db.COLLECTION]['es100_152a354b5e66']
    assert saved['owner_uid'] == 'user-b'
    assert saved['last_wiped_at'] is not None

    # 8. User B unbinds cleanly; User A can bind normally afterward
    unbind_b = client.post('/v1/es100/devices/152a354b5e66/unbind')
    assert unbind_b.status_code == 200
    assert unbind_b.json() == {'hardware_id': '152a354b5e66', 'unbound': True}

    current_uid['value'] = 'user-a'
    status_after = client.get('/v1/es100/devices/152a354b5e66')
    assert status_after.json()['status'] == 'unbound'

    reclaim = client.post('/v1/es100/devices/152a354b5e66/claim', json={})
    assert reclaim.status_code == 200
    assert reclaim.json()['transferred'] is False

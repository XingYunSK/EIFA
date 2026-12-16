"""Account center HTTP contract with disposable PostgreSQL and Redis."""

import asyncio
import os
from types import SimpleNamespace
from uuid import uuid4

import pytest
import redis
from fastapi import FastAPI
from fastapi.testclient import TestClient


@pytest.fixture
def login(monkeypatch):
    if not os.getenv('HOLLAMUSE_TEST_DSN') or not os.getenv('HOLLAMUSE_TEST_REDIS'):
        pytest.skip('requires disposable Postgres and Redis')
    from routers import hollamuse_auth as api

    monkeypatch.setenv('HOLLAMUSE_AUTH_DSN', os.environ['HOLLAMUSE_TEST_DSN'])
    monkeypatch.setenv('HOLLAMUSE_AUTH_PROVIDER', 'postgres')
    monkeypatch.setenv('HOLLAMUSE_OMI_SERVICE_SECRET', 'fixture')
    monkeypatch.setattr(api, 'r', redis.Redis.from_url(os.environ['HOLLAMUSE_TEST_REDIS']))
    state = SimpleNamespace(identity={'account_id': 10086, 'session_id': 'device-a'}, status=200, identity_status=200)

    def get(url, headers, timeout, allow_redirects):
        assert not allow_redirects and timeout > 0
        if url == 'https://www.hollamuse.com/api/auth/mobile/identity':
            assert headers == {'Authorization': 'Bearer website-test'}
            return SimpleNamespace(status_code=state.identity_status, json=lambda: state.identity)
        assert url.startswith('https://www.hollamuse.com/api/auth/internal/omi/accounts/')
        assert headers == {'Authorization': 'Bearer fixture'}
        return SimpleNamespace(status_code=state.status)

    monkeypatch.setattr(api.accounts.requests, 'get', get)
    app = FastAPI()
    app.include_router(api.router)
    with TestClient(app, base_url='http://testserver/v1/hollamuse/auth/') as client:
        state.exchange = lambda: client.post(
            'center/exchange', headers={'Authorization': 'Bearer website-test'}, json={'account_id': 'ignored'}
        )
        yield client, api.accounts, state


def auth(data):
    return {'Authorization': 'Bearer ' + data['token']}


def test_two_devices_same_owner(login):
    from utils.other.endpoints import _verify_ws_auth, verify_token, get_current_user_uid_for_deletion_status

    client, accounts, state = login
    first = state.exchange().json()
    state.identity = {'account_id': '10086', 'session_id': 'device-b'}
    second = state.exchange().json()
    assert first['uid'] == second['uid'] == 'hm_10086'
    assert first['token'] != second['token'] and first['token'].startswith('hm1_')
    assert verify_token(first['token']) == _verify_ws_auth(auth(second)['Authorization']) == 'hm_10086'
    assert get_current_user_uid_for_deletion_status(authorization=auth(first)['Authorization']) == 'hm_10086'
    assert client.post('logout', headers=auth(first)).is_success
    assert client.post('session', headers=auth(first)).status_code == 401
    assert client.post('session', headers=auth(second)).json()['account_id'] == '10086'
    accounts.revoke(second['uid'])
    assert client.post('session', headers=auth(second)).status_code == 401


def test_revocation_and_outage(login):
    client, _, state = login
    data = state.exchange().json()
    state.status = 503
    assert client.post('session', headers=auth(data)).status_code == 503
    state.status = 401
    assert client.post('session', headers=auth(data)).status_code == 401
    state.status = 200
    assert client.post('session', headers=auth(data)).status_code == 401


def test_only_center_identity(login, monkeypatch):
    client, _, state = login
    for path in ('password', 'sms/send', 'sms/verify', 'apple'):
        assert client.post(path).status_code == 404
    assert client.post('center/exchange').status_code == 401
    state.identity_status = 401
    assert state.exchange().status_code == 401
    state.identity_status = 200
    monkeypatch.delenv('HOLLAMUSE_OMI_SERVICE_SECRET')
    assert state.exchange().status_code == 503


@pytest.mark.parametrize(
    'identity', [{}, None, {'account_id': 'invalid/id', 'session_id': 's'}, {'account_id': '10086', 'session_id': ''}]
)
def test_malformed_identity(login, identity):
    _, _, state = login
    state.identity = identity
    assert state.exchange().status_code == 502


def test_es100_ownership(login):
    client, _, state = login
    owner = state.exchange().json()
    device = uuid4().hex + uuid4().hex
    assert client.post(
        'es100', headers=auth(owner), json={'device': device, 'action': 'bind', 'previous_owner': owner['uid']}
    ).is_success
    state.identity = {'account_id': 'other-id', 'session_id': 'second'}
    other = state.exchange().json()
    assert client.post('es100', headers=auth(other), json={'device': device, 'action': 'check'}).status_code == 409
    assert client.post('es100', headers=auth(owner), json={'device': device, 'action': 'check'}).is_success


@pytest.mark.parametrize('status,code', [(401, 4004), (503, 1013)])
def test_active_socket_recheck(login, status, code):
    _, accounts, state = login
    data = state.exchange().json()

    async def run():
        closed = asyncio.Event()
        sent = []

        async def app(scope, receive, send):
            await send({'type': 'websocket.accept'})
            state.status = status
            await closed.wait()

        async def send(message):
            sent.append(message)
            if message['type'] == 'websocket.close':
                closed.set()

        middleware = accounts.HollaMuseWebSocketMiddleware(app)
        middleware.interval = 0.01
        scope = {'type': 'websocket', 'state': {'hollamuse_session': accounts.digest(data['token'])}}
        await asyncio.wait_for(middleware(scope, None, send), 2)
        assert sent[-1]['code'] == code

    asyncio.run(run())

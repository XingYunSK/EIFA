"""Run with disposable HOLLAMUSE_TEST_DSN and HOLLAMUSE_TEST_REDIS databases."""

import os
import time
from types import SimpleNamespace

import jwt
import pytest
import redis
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import FastAPI
from fastapi.testclient import TestClient


@pytest.fixture
def login(monkeypatch):
    if not os.getenv('HOLLAMUSE_TEST_DSN') or not os.getenv('HOLLAMUSE_TEST_REDIS'):
        pytest.skip('requires disposable Postgres and Redis')
    from routers import hollamuse_auth as api

    monkeypatch.setenv('HOLLAMUSE_AUTH_DSN', os.environ['HOLLAMUSE_TEST_DSN'])
    monkeypatch.setenv('HOLLAMUSE_AUTH_PROVIDER', 'postgres')
    monkeypatch.setenv('HOLLAMUSE_APPLE_CLIENT_ID', 'test.hollamuse')
    monkeypatch.setenv('HOLLAMUSE_OTP_KEY', os.urandom(32).hex())
    monkeypatch.setattr(api, 'r', redis.Redis.from_url(os.environ['HOLLAMUSE_TEST_REDIS']))
    sent = {}
    monkeypatch.setattr(api, 'send_sms', sent.__setitem__)
    app = FastAPI()
    app.include_router(api.router)
    with TestClient(app, base_url='http://testserver/v1/hollamuse/auth/') as client:
        yield client, api, sent


def test_sms_session(login):
    from utils.other.endpoints import _verify_ws_auth, get_current_user_uid_for_deletion_status, verify_token

    client, api, sent = login
    phone = '13800000000'
    assert client.post('sms/send', json={'phone': '123'}).status_code == 422
    assert client.post('sms/send', json={'phone': phone}).status_code == 200
    assert client.post('sms/send', json={'phone': phone}).status_code == 429
    payload = {'phone': phone, 'code': sent[phone]}
    first = client.post('sms/verify', json=payload).json()
    assert client.post('sms/verify', json=payload).status_code == 401
    assert verify_token(first['token']) == first['uid']
    headers = {'Authorization': 'Bearer ' + first['token']}
    assert _verify_ws_auth(headers['Authorization']) == first['uid']
    assert get_current_user_uid_for_deletion_status(authorization=headers['Authorization']) == first['uid']
    assert client.post('session', headers=headers).json()['uid'] == first['uid']
    other = api.accounts.issue('sms', '13900000000')
    assert verify_token(other['token']) != first['uid']
    second = api.accounts.issue('sms', phone)
    assert second['uid'] == first['uid']
    assert client.post('logout', headers=headers).is_success
    assert client.post('session', headers=headers).status_code == 401
    assert verify_token(second['token']) == first['uid']
    api.accounts.revoke(first['uid'], delete=True)
    with pytest.raises(api.accounts.InvalidIdTokenError):
        verify_token(second['token'])
    assert verify_token(other['token']) == other['uid']


def test_attempt_limit_and_expiry(login):
    client, api, sent = login
    for phone in ['13600000000', '13700000000']:
        assert client.post('sms/send', json={'phone': phone}).is_success
        if phone.startswith('136'):
            wrong = f'{(int(sent[phone]) + 1) % 1000000:06}'
            for _ in range(5):
                assert client.post('sms/verify', json={'phone': phone, 'code': wrong}).status_code == 401
        else:
            api.r.expire('hollamuse:sms:' + api.keyed(phone), 0)
        assert client.post('sms/verify', json={'phone': phone, 'code': sent[phone]}).status_code == 401


def test_apple(login, monkeypatch):
    client, api, _ = login
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(api.apple_keys, 'get_signing_key_from_jwt', lambda _: SimpleNamespace(key=key.public_key()))
    for audience, expected in [('other', 401), ('test.hollamuse', 200)]:
        nonce = client.post('apple/nonce').json()['nonce']
        claims = dict(
            sub='apple-id',
            aud=audience,
            nonce=nonce,
            iss='https://appleid.apple.com',
            exp=int(time.time()) + 60,
            iat=int(time.time()),
        )
        payload = dict(identity_token=jwt.encode(claims, key, algorithm='RS256'), nonce=nonce)
        assert client.post('apple', json=payload).status_code == expected
        assert client.post('apple', json=payload).status_code == 401


def test_apple_revocation_requires_same_owner(login, monkeypatch):
    from routers import auth

    client, api, _ = login
    for name in ['TEAM_ID', 'KEY_ID', 'PRIVATE_KEY']:
        monkeypatch.setenv('HOLLAMUSE_APPLE_' + name, 'test')
    monkeypatch.setattr(auth, '_generate_apple_client_secret', lambda *_: 'test-secret')
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(api.apple_keys, 'get_signing_key_from_jwt', lambda _: SimpleNamespace(key=key.public_key()))
    session = api.accounts.issue('apple', 'original')
    calls = []

    def exchange(url, **kwargs):
        calls.append(url)
        claims = dict(
            sub=kwargs['data'].get('code'),
            aud='test.hollamuse',
            iss='https://appleid.apple.com',
            exp=int(time.time()) + 60,
            iat=int(time.time()),
        )
        tokens = {'id_token': jwt.encode(claims, key, algorithm='RS256'), 'refresh_token': 'test'}
        return SimpleNamespace(status_code=200, json=lambda: tokens, raise_for_status=lambda: None)

    monkeypatch.setattr(api.requests, 'post', exchange)
    headers = {'Authorization': 'Bearer ' + session['token']}
    assert client.post('apple/revoke', headers=headers, json={'code': 'different'}).status_code == 403
    assert len(calls) == 1
    assert client.post('apple/revoke', headers=headers, json={'code': 'original'}).is_success
    assert calls[-1] == 'https://appleid.apple.com/auth/revoke'


def test_password_enrollment_and_reset_preserve_sms_owner(login):
    client, api, sent = login
    phone = '13600000001'
    data = {'phone': phone, 'password': 'one-long-test-password'}
    assert client.post('password', json=data).status_code == 401
    assert client.post('sms/send', json={'phone': phone}).status_code == 200
    first = client.post('sms/verify', json={**data, 'code': sent[phone], 'invite': 'TEST'}).json()
    assert client.post('password', json=data).json()['uid'] == first['uid']
    api.r.delete('hollamuse:sms:' + api.keyed(phone) + ':minute')
    assert client.post('sms/send', json={'phone': phone}).status_code == 200
    reset = dict(data, password='different-test-password')
    assert client.post('sms/verify', json={**reset, 'code': sent[phone]}).json()['uid'] == first['uid']
    assert client.post('password', json=data).status_code == 401
    assert client.post('password', json=reset).json()['uid'] == first['uid']
    assert client.post('session', headers={'Authorization': 'Bearer ' + first['token']}).status_code == 401
    with api.accounts.connect() as db:
        assert (
            db.execute('SELECT invite_code FROM hollamuse_login_preferences WHERE uid=%s', (first['uid'],)).fetchone()[
                0
            ]
            == 'TEST'
        )

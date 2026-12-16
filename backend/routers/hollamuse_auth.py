"""Sign in with Apple or mainland SMS. Mounted only on Hollamuse deployments."""

import hashlib
import hmac
import os
import secrets
from typing import Literal

import jwt
import requests
from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field, SecretStr

from database.redis_db import r
from utils import hollamuse_auth as accounts
from utils.hollamuse_sms import send_sms

router = APIRouter(prefix='/v1/hollamuse/auth')
apple_keys = jwt.PyJWKClient('https://appleid.apple.com/auth/keys', timeout=5)


class Phone(BaseModel):
    phone: str = Field(pattern=r'^1[3-9][0-9]{9}$')


class PasswordLogin(Phone):
    password: SecretStr = Field(min_length=10, max_length=128)


class Verification(Phone):
    password: SecretStr | None = Field(default=None, min_length=10, max_length=128)
    invite: str = Field(default='', max_length=64)
    code: str = Field(pattern=r'^[0-9]{6}$')


class Apple(BaseModel):
    identity_token: str = Field(min_length=1, max_length=8192)
    nonce: str = Field(pattern=r'^[a-f0-9]{64}$')


def limit(key: str, count: int, seconds: int):
    hits, _ = r.pipeline().incr(key).expire(key, seconds, nx=True).execute()
    if hits > count:
        raise HTTPException(429, 'Too many requests')


def keyed(value: str):
    return hmac.new(os.environ['HOLLAMUSE_OTP_KEY'].encode(), value.encode(), 'sha256').hexdigest()


if os.getenv('HOLLAMUSE_LOCAL_DEV') == 'true':

    class Pairing(BaseModel):
        code: str = Field(pattern=r'^[a-f0-9]{64}$')

    @router.post('/pair')
    def pair(data: Pairing):
        key = 'hollamuse:pair:' + hashlib.sha256(data.code.encode()).hexdigest()
        if not r.getdel(key):
            raise HTTPException(401, 'Invalid or expired pairing code')
        return accounts.issue('development', 'local-iphone')


@router.post('/sms/send')
def send(data: Phone, request: Request):
    key = 'hollamuse:sms:' + keyed(data.phone)
    limit(key + ':minute', 1, 60)
    limit(key + ':day', 10, 86400)
    limit('hollamuse:sms:ip:' + request.client.host, 30, 3600)
    limit('hollamuse:sms:total', int(os.getenv('HOLLAMUSE_SMS_DAILY_LIMIT', '500')), 86400)
    code = f'{secrets.randbelow(1000000):06d}'
    send_sms(data.phone, code)
    r.pipeline().hset(key, mapping={'hash': keyed(data.phone + code), 'tries': 5}).expire(key, 300).execute()
    return {'sent': True}


# Consume or decrement atomically, including concurrent attempts across workers.
_CONSUME = '''
local expected = redis.call('HGET',KEYS[1],'hash')
if not expected then return 0 end
if expected == ARGV[1] then redis.call('DEL',KEYS[1]); return 1 end
if redis.call('HINCRBY',KEYS[1],'tries',-1) <= 0 then redis.call('DEL',KEYS[1]) end
return 0
'''


@router.post('/sms/verify')
def verify(data: Verification):
    if not r.eval(_CONSUME, 1, 'hollamuse:sms:' + keyed(data.phone), keyed(data.phone + data.code)):
        raise HTTPException(401, 'Invalid or expired code')
    return accounts.issue(
        'sms',
        data.phone,
        password=data.password.get_secret_value() if data.password else None,
        invite=data.invite.strip(),
    )


@router.post('/password')
def password_login(data: PasswordLogin, request: Request):
    limit('hollamuse:password:ip:' + request.client.host, 30, 300)
    limit('hollamuse:password:phone:' + keyed(data.phone), 10, 300)
    result = accounts.password_login(data.phone, data.password.get_secret_value())
    if not result:
        raise HTTPException(401, 'Invalid phone number or password')
    return result


@router.post('/apple/nonce')
def challenge(request: Request):
    limit('hollamuse:apple:ip:' + request.client.host, 60, 60)
    nonce = secrets.token_hex(32)
    r.set('hollamuse:apple:' + nonce, 1, ex=300)
    return {'nonce': nonce}


@router.post('/apple')
def apple(data: Apple):
    key = 'hollamuse:apple:' + data.nonce
    if not r.getdel(key):
        raise HTTPException(401, 'Expired challenge')
    try:
        signing_key = apple_keys.get_signing_key_from_jwt(data.identity_token)
        claims = jwt.decode(
            data.identity_token,
            signing_key.key,
            algorithms=['RS256'],
            audience=os.environ['HOLLAMUSE_APPLE_CLIENT_ID'],
            issuer='https://appleid.apple.com',
            options={'require': ['exp', 'iat', 'sub', 'nonce']},
        )
    except jwt.PyJWKClientConnectionError:
        raise HTTPException(503, 'Apple verification unavailable') from None
    except jwt.PyJWTError:
        raise HTTPException(401, 'Invalid Apple identity') from None
    if claims['nonce'] != data.nonce or not claims['sub']:
        raise HTTPException(401, 'Invalid Apple identity')
    return accounts.issue('apple', claims['sub'])


@router.post('/session')
def restore(authorization: str = Header('')):
    try:
        return accounts.session(authorization.removeprefix('Bearer '))
    except accounts.InvalidIdTokenError:
        raise HTTPException(401, 'Expired session') from None


@router.post('/logout')
def logout(authorization: str = Header('')):
    with accounts.connect() as db:
        db.execute(
            'DELETE FROM hollamuse_sessions WHERE digest=%s', (accounts.digest(authorization.removeprefix('Bearer ')),)
        )
    return {'signed_out': True}


class AppleAuthorization(BaseModel):
    code: str = Field(min_length=1, max_length=2048)


@router.post('/apple/revoke')
def revoke_apple(data: AppleAuthorization, authorization: str = Header('')):
    from routers.auth import _generate_apple_client_secret

    owner = restore(authorization)
    if owner['provider'] != 'apple':
        raise HTTPException(403, 'Apple account required')
    with accounts.connect() as db:
        row = db.execute('SELECT subject FROM hollamuse_accounts WHERE uid=%s', (owner['uid'],)).fetchone()
    client_id = os.environ['HOLLAMUSE_APPLE_CLIENT_ID']
    secret = _generate_apple_client_secret(
        client_id,
        os.environ['HOLLAMUSE_APPLE_TEAM_ID'],
        os.environ['HOLLAMUSE_APPLE_KEY_ID'],
        os.environ['HOLLAMUSE_APPLE_PRIVATE_KEY'].replace('\\n', '\n'),
    )
    client = dict(client_id=client_id, client_secret=secret)
    try:
        response = requests.post(
            'https://appleid.apple.com/auth/token',
            timeout=6,
            allow_redirects=False,
            data=dict(client, code=data.code, grant_type='authorization_code'),
        )
        response.raise_for_status()
        tokens = response.json()
        identity = tokens['id_token']
        key = apple_keys.get_signing_key_from_jwt(identity)
        claims = jwt.decode(
            identity,
            key.key,
            algorithms=['RS256'],
            issuer='https://appleid.apple.com',
            audience=client_id,
            options={'require': ['sub', 'exp', 'iat']},
        )
        if not row or claims['sub'] != row[0]:
            raise HTTPException(403, 'Apple account mismatch')
        revoked = requests.post(
            'https://appleid.apple.com/auth/revoke',
            timeout=6,
            allow_redirects=False,
            data=dict(client, token=tokens['refresh_token'], token_type_hint='refresh_token'),
        )
        if revoked.status_code == 200:
            return {'revoked': True}
    except (requests.RequestException, ValueError, KeyError, jwt.PyJWTError):
        pass
    raise HTTPException(503, 'Apple authorization could not be revoked')


class BandRequest(BaseModel):
    device: str = Field(pattern=r'^[0-9a-f]{64}$')
    action: Literal['bind', 'check', 'release', 'appeal']
    previous_owner: str | None = Field(default=None, pattern=r'^(hm_[0-9a-f]{32}|local-dev-user)$')


@router.post('/es100')
def es100(data: BandRequest, authorization: str = Header('')):
    user = restore(authorization)
    uid = user['uid']
    if data.action in ('bind', 'appeal'):
        limit('hollamuse:band:' + uid, 60, 3600)
    with accounts.connect() as db:
        return manage_band(db, uid, data)


def manage_band(db, uid, data):
    # Serialize even the first claim, when no row exists to lock yet.
    key = bytes.fromhex(data.device)
    db.execute('SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))', (data.device,))
    row = db.execute('SELECT uid, since FROM hollamuse_bands WHERE device=%s FOR UPDATE', (key,)).fetchone()
    if data.action == 'appeal':
        if not row or row[0] == uid:
            raise HTTPException(409, 'Binding changed')
        ticket = db.execute(
            '''INSERT INTO hollamuse_band_appeals (device, applicant) VALUES (%s,%s)
            ON CONFLICT (device, applicant) DO UPDATE SET applicant=excluded.applicant RETURNING ticket''',
            (key, uid),
        ).fetchone()[0]
        return {'ticket': ticket}
    if row and row[0] != uid:
        raise HTTPException(409, 'Bound to another account')
    if data.action == 'release':
        if row:
            db.execute('DELETE FROM hollamuse_bands WHERE device=%s AND uid=%s', (key, uid))
        return {'released': True}
    if not row:
        if data.action != 'bind':
            raise HTTPException(404, 'Pair the band first')
        # The original local build used this fixed placeholder before PostgreSQL accounts existed.
        if data.previous_owner not in (None, uid, 'local-dev-user'):
            legacy = db.execute(
                'SELECT provider FROM hollamuse_accounts WHERE uid=%s', (data.previous_owner,)
            ).fetchone()
            if legacy != ('development',):
                raise HTTPException(403, 'Use the original account to unpair')
        row = db.execute(
            'INSERT INTO hollamuse_bands(device, uid) VALUES (%s,%s) RETURNING uid, since', (key, uid)
        ).fetchone()
    return {'since': int(row[1].timestamp()) + 1}

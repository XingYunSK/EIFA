"""Sign in with Apple or mainland SMS. Mounted only on Hollamuse deployments."""

import hashlib
import hmac
import json
import os
import secrets
from datetime import datetime, timezone
from urllib.parse import quote, urlencode

import jwt
import requests
from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field

from database.redis_db import r
from utils import hollamuse_auth as accounts

router = APIRouter(prefix='/v1/hollamuse/auth')
apple_keys = jwt.PyJWKClient('https://appleid.apple.com/auth/keys', timeout=5)


class Phone(BaseModel):
    phone: str = Field(pattern=r'^1[3-9][0-9]{9}$')


class Verification(Phone):
    code: str = Field(pattern=r'^[0-9]{6}$')


class Apple(BaseModel):
    identity_token: str = Field(min_length=1, max_length=8192)
    nonce: str = Field(pattern=r'^[a-f0-9]{64}$')


def limit(key: str, count: int, seconds: int):
    hits, _ = r.pipeline().incr(key).expire(key, seconds, nx=True).execute()
    if hits > count:
        raise HTTPException(429, 'Too many requests')


def send_sms(phone: str, code: str):
    # Alibaba Cloud RPC SendSms, ACS3 signature. Keep the phone and code in the POST body.
    body = urlencode(
        sorted(
            {
                'PhoneNumbers': phone,
                'SignName': os.environ['HOLLAMUSE_SMS_SIGN_NAME'],
                'TemplateCode': os.environ['HOLLAMUSE_SMS_TEMPLATE_CODE'],
                'TemplateParam': json.dumps({'code': code}, separators=(',', ':')),
            }.items()
        ),
        quote_via=quote,
    ).encode()
    payload_hash = hashlib.sha256(body).hexdigest()
    headers = {
        'host': 'dysmsapi.aliyuncs.com',
        'content-type': 'application/x-www-form-urlencoded',
        'x-acs-action': 'SendSms',
        'x-acs-version': '2017-05-25',
        'x-acs-content-sha256': payload_hash,
        'x-acs-date': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'x-acs-signature-nonce': secrets.token_hex(16),
    }
    names = ';'.join(sorted(headers))
    canonical = ''.join(f'{key}:{headers[key]}\n' for key in sorted(headers))
    request = f'POST\n/\n\n{canonical}\n{names}\n{payload_hash}'
    message = 'ACS3-HMAC-SHA256\n' + hashlib.sha256(request.encode()).hexdigest()
    signature = hmac.new(os.environ['HOLLAMUSE_SMS_ACCESS_KEY_SECRET'].encode(), message.encode(), 'sha256').hexdigest()
    headers['authorization'] = (
        f"ACS3-HMAC-SHA256 Credential={os.environ['HOLLAMUSE_SMS_ACCESS_KEY_ID']},"
        f'SignedHeaders={names},Signature={signature}'
    )
    try:
        result = requests.post(
            'https://dysmsapi.aliyuncs.com/', data=body, headers=headers, timeout=6, allow_redirects=False
        )
        if result.status_code == 200 and result.json().get('Code') == 'OK':
            return
    except (requests.RequestException, ValueError):
        pass
    raise HTTPException(503, 'SMS delivery unavailable')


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
    return accounts.issue('sms', data.phone)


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

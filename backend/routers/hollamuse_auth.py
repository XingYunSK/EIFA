"""Hollamuse account center exchange, business sessions and ES100 ownership."""

import hashlib
import os
import re
from typing import Literal

from fastapi import APIRouter, Header, HTTPException, Request, Response
from pydantic import BaseModel, Field

from database.redis_db import r
from utils import hollamuse_auth as accounts

router = APIRouter(prefix='/v1/hollamuse/auth')


def limit(key: str, count: int, seconds: int):
    hits, _ = r.pipeline().incr(key).expire(key, seconds, nx=True).execute()
    if hits > count:
        raise HTTPException(429, 'Too many requests')


if os.getenv('HOLLAMUSE_LOCAL_DEV') == 'true':

    class Pairing(BaseModel):
        code: str = Field(pattern=r'^[a-f0-9]{64}$')

    @router.post('/pair')
    def pair(data: Pairing):
        key = 'hollamuse:pair:' + hashlib.sha256(data.code.encode()).hexdigest()
        if not r.getdel(key):
            raise HTTPException(401, 'Invalid or expired pairing code')
        return accounts.issue_development()


@router.post('/center/exchange')
def exchange(request: Request, response: Response, authorization: str = Header('')):
    if not re.fullmatch(r'Bearer [!-~]{1,8192}', authorization):
        raise HTTPException(401, 'Account center sign-in required')
    limit('hollamuse:center:ip:' + request.client.host, 60, 60)
    response.headers['Cache-Control'] = 'no-store'
    try:
        return accounts.exchange(authorization)
    except accounts.InvalidIdTokenError:
        raise HTTPException(401, 'Sign in again') from None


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


class BandRequest(BaseModel):
    device: str = Field(pattern=r'^[0-9a-f]{64}$')
    action: Literal['bind', 'check', 'release', 'appeal']
    previous_owner: str | None = Field(default=None, pattern=r'^(hm_[A-Za-z0-9_-]{1,125}|local-dev-user)$')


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

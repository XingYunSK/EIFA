"""Mainland identity store. Only digests of bearer tokens are persisted."""

import asyncio
import hashlib
import os
import re
import secrets
from functools import lru_cache
from types import SimpleNamespace

import requests
from fastapi import HTTPException
from firebase_admin.auth import InvalidIdTokenError, UserNotFoundError


def enabled() -> bool:
    return os.getenv('HOLLAMUSE_AUTH_PROVIDER') == 'postgres'


def connect():
    import psycopg

    return psycopg.connect(os.environ['HOLLAMUSE_AUTH_DSN'], connect_timeout=4)


@lru_cache(maxsize=1)
def initialize():
    with connect() as db:
        db.execute('SELECT pg_advisory_xact_lock(728214215)')
        db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_accounts (
            uid text PRIMARY KEY, provider text NOT NULL, subject text NOT NULL,
            UNIQUE (provider, subject))''')
        db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_sessions (
            digest bytea PRIMARY KEY, uid text NOT NULL REFERENCES hollamuse_accounts ON DELETE CASCADE,
            expires_at timestamptz NOT NULL DEFAULT now() + interval '30 days')''')
        db.execute('ALTER TABLE hollamuse_sessions ADD COLUMN IF NOT EXISTS center_sid text')
        db.execute('CREATE INDEX IF NOT EXISTS hollamuse_session_owner ON hollamuse_sessions(uid)')
        db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_bands (
            device bytea PRIMARY KEY, uid text NOT NULL REFERENCES hollamuse_accounts ON DELETE CASCADE,
            since timestamptz NOT NULL DEFAULT clock_timestamp())''')
        db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_band_appeals (
            ticket bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
            device bytea NOT NULL REFERENCES hollamuse_bands ON DELETE CASCADE,
            applicant text NOT NULL REFERENCES hollamuse_accounts ON DELETE CASCADE,
            requested_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(device, applicant))''')


def digest(token: str) -> bytes:
    return hashlib.sha256(token.encode()).digest()


CENTER = 'https://www.hollamuse.com/api/auth'


def _center_get(path, authorization):
    try:
        response = requests.get(
            CENTER + path, headers={'Authorization': authorization}, timeout=5, allow_redirects=False
        )
    except requests.RequestException:
        raise HTTPException(503, 'Account center unavailable') from None
    if response.status_code in (401, 403):
        raise InvalidIdTokenError('Account center session revoked')
    if response.status_code not in (200, 204):
        raise HTTPException(503, 'Account center unavailable')
    return response


def _check_center(account_id, sid):
    secret = os.getenv('HOLLAMUSE_OMI_SERVICE_SECRET')
    if not secret:
        raise HTTPException(503, 'Account center not configured')
    _center_get(f'/internal/omi/accounts/{account_id}/sessions/{sid}', 'Bearer ' + secret)


def exchange(authorization):
    response = _center_get('/mobile/identity', authorization)
    try:
        identity = response.json()
    except ValueError:
        raise HTTPException(502, 'Invalid account identity') from None
    if not isinstance(identity, dict):
        raise HTTPException(502, 'Invalid account identity')
    account_id, sid = identity.get('account_id'), identity.get('session_id')
    if type(account_id) is int:
        account_id = str(account_id)
    if (
        not isinstance(account_id, str)
        or not re.fullmatch(r'[A-Za-z0-9_-]{1,125}', account_id)
        or not isinstance(sid, str)
        or not re.fullmatch(r'[A-Za-z0-9_-]{1,256}', sid)
    ):
        raise HTTPException(502, 'Invalid account identity')
    _check_center(account_id, sid)
    return _issue('center', account_id, sid)


def issue_development():
    if os.getenv('HOLLAMUSE_LOCAL_DEV') != 'true':
        raise InvalidIdTokenError('Development pairing disabled')
    return _issue('development', 'local-iphone', None)


def _issue(provider, subject, sid):
    initialize()
    uid = 'hm_' + subject if provider == 'center' else 'local-dev-user'
    with connect() as db:
        db.execute(
            'INSERT INTO hollamuse_accounts(uid,provider,subject) VALUES (%s,%s,%s) ON CONFLICT DO NOTHING',
            (uid, provider, subject),
        )
        if db.execute('SELECT provider,subject FROM hollamuse_accounts WHERE uid=%s FOR UPDATE', (uid,)).fetchone() != (
            provider,
            subject,
        ):
            raise HTTPException(409, 'Incompatible existing owner')
        if os.getenv('HOLLAMUSE_DATABASE_DSN'):
            from database.hollamuse_postgres import create_profile

            create_profile(db, uid)
        token = 'hm1_' + secrets.token_urlsafe(32)
        db.execute('DELETE FROM hollamuse_sessions WHERE uid=%s AND (expires_at <= now() OR center_sid=%s)', (uid, sid))
        (expires,) = db.execute(
            'INSERT INTO hollamuse_sessions(digest,uid,center_sid) VALUES (%s,%s,%s) RETURNING expires_at',
            (digest(token), uid, sid),
        ).fetchone()
        return dict(
            uid=uid,
            token=token,
            provider=provider,
            account_id=subject if sid else None,
            expires_at=int(expires.timestamp()),
        )


def session(token: str):
    if not token.startswith('hm1_') or len(token) != 47:
        raise InvalidIdTokenError('Invalid session')
    return session_by_digest(digest(token))


def session_by_digest(token_digest: bytes):
    initialize()
    with connect() as db:
        row = db.execute(
            '''SELECT uid, provider, expires_at, subject, center_sid FROM hollamuse_sessions
            JOIN hollamuse_accounts USING(uid) WHERE digest=%s AND expires_at > now()''',
            (token_digest,),
        ).fetchone()
    if not row:
        raise InvalidIdTokenError('Expired session')
    uid, provider, expires, subject, sid = row
    if provider == 'center' and uid == 'hm_' + subject and sid:
        try:
            _check_center(subject, sid)
        except InvalidIdTokenError:
            with connect() as db:
                db.execute('DELETE FROM hollamuse_sessions WHERE digest=%s', (token_digest,))
            raise
    elif provider != 'development' or os.getenv('HOLLAMUSE_LOCAL_DEV') != 'true':
        raise InvalidIdTokenError('Account center sign-in required')
    return dict(uid=uid, provider=provider, account_id=subject if sid else None, expires_at=int(expires.timestamp()))


def get_user(uid: str):
    initialize()
    with connect() as db:
        row = db.execute('SELECT provider, subject FROM hollamuse_accounts WHERE uid=%s', (uid,)).fetchone()
    if not row:
        raise UserNotFoundError('No user record')
    return SimpleNamespace(
        uid=uid,
        email=None,
        email_verified=False,
        display_name=None,
        disabled=False,
        photo_url=None,
        phone_number=None,
        provider_data=[],
    )


def revoke(uid: str, *, delete=False):
    initialize()
    with connect() as db:
        db.execute('DELETE FROM hollamuse_sessions WHERE uid=%s', (uid,))
        if delete:
            db.execute('DELETE FROM hollamuse_accounts WHERE uid=%s', (uid,))


class HollaMuseWebSocketMiddleware:
    """Recheck accepted mobile sockets against the authoritative login session."""

    interval = 30

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "websocket":
            return await self.app(scope, receive, send)
        accepted = asyncio.Event()
        closed = False

        async def tracked_send(message):
            nonlocal closed
            if closed:
                return
            if message["type"] == "websocket.close":
                closed = True
            await send(message)
            if message["type"] == "websocket.accept":
                accepted.set()

        async def watch():
            await accepted.wait()
            try:
                while True:
                    await asyncio.sleep(self.interval)
                    identity = scope.get("state", {}).get("hollamuse_session")
                    if identity is not None:
                        await asyncio.to_thread(session_by_digest, identity)
            except InvalidIdTokenError:
                await tracked_send({"type": "websocket.close", "code": 4004, "reason": "Login session revoked"})
            except Exception:
                await tracked_send({"type": "websocket.close", "code": 1013, "reason": "Account service unavailable"})

        application = asyncio.create_task(self.app(scope, receive, tracked_send))
        watcher = asyncio.create_task(watch())
        try:
            done, _ = await asyncio.wait((application, watcher), return_when=asyncio.FIRST_COMPLETED)
            if watcher in done and application not in done:
                # Give capture handlers time to observe the disconnect and flush the owner-bound audio.
                await asyncio.wait_for(asyncio.shield(application), timeout=5)
            else:
                await application
        except asyncio.TimeoutError:
            if not closed:
                raise
        finally:
            application.cancel()
            watcher.cancel()
            await asyncio.gather(application, watcher, return_exceptions=True)

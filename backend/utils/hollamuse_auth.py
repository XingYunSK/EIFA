"""Mainland identity store. Only digests of bearer tokens are persisted."""

import hashlib
import os
import secrets
from functools import lru_cache
from types import SimpleNamespace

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


def issue(provider: str, subject: str):
    initialize()
    token = 'hm1_' + secrets.token_urlsafe(32)
    with connect() as db:
        (uid,) = db.execute(
            '''INSERT INTO hollamuse_accounts VALUES (%s, %s, %s)
            ON CONFLICT (provider, subject) DO UPDATE SET subject=excluded.subject RETURNING uid''',
            ('hm_' + secrets.token_hex(16), provider, subject),
        ).fetchone()
        if os.getenv('HOLLAMUSE_DATABASE_DSN'):
            from database.hollamuse_postgres import create_profile

            create_profile(db, uid)
        db.execute('DELETE FROM hollamuse_sessions WHERE uid=%s AND expires_at <= now()', (uid,))
        (expires,) = db.execute(
            'INSERT INTO hollamuse_sessions (digest, uid) VALUES (%s,%s) RETURNING expires_at', (digest(token), uid)
        ).fetchone()
    return dict(uid=uid, token=token, provider=provider, expires_at=int(expires.timestamp()))


def session(token: str):
    if not token.startswith('hm1_') or len(token) != 47:
        raise InvalidIdTokenError('Invalid session')
    initialize()
    with connect() as db:
        row = db.execute(
            '''SELECT uid, provider, expires_at FROM hollamuse_sessions
            JOIN hollamuse_accounts USING(uid) WHERE digest=%s AND expires_at > now()''',
            (digest(token),),
        ).fetchone()
    if not row:
        raise InvalidIdTokenError('Expired session')
    return dict(uid=row[0], provider=row[1], expires_at=int(row[2].timestamp()))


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
        phone_number='+86' + row[1] if row[0] == 'sms' else None,
        provider_data=[],
    )


def revoke(uid: str, *, delete=False):
    initialize()
    with connect() as db:
        db.execute('DELETE FROM hollamuse_sessions WHERE uid=%s', (uid,))
        if delete:
            db.execute('DELETE FROM hollamuse_accounts WHERE uid=%s', (uid,))

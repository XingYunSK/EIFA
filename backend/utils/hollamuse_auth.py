"""Mainland identity store. Only digests of bearer tokens are persisted."""

import hashlib
import hmac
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
        db.execute('''CREATE TABLE IF NOT EXISTS hollamuse_login_preferences (
            uid text PRIMARY KEY REFERENCES hollamuse_accounts ON DELETE CASCADE,
            password_hash bytea, invite_code text)''')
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


def _password_hash(password: str, salt: bytes) -> bytes:
    return salt + hashlib.scrypt(password.encode(), salt=salt, n=2**15, r=8, p=3, maxmem=64 * 1024**2)


def password_login(phone: str, password: str):
    initialize()
    with connect() as db:
        row = db.execute(
            """SELECT uid, password_hash FROM hollamuse_accounts JOIN hollamuse_login_preferences USING(uid)
               WHERE provider='sms' AND subject=%s AND password_hash IS NOT NULL""",
            (phone,),
        ).fetchone()
    expected = bytes(row[1]) if row else bytes(80)
    if not hmac.compare_digest(_password_hash(password, expected[:16]), expected) or not row:
        return None
    with connect() as db:
        if not db.execute(
            'SELECT 1 FROM hollamuse_login_preferences WHERE uid=%s AND password_hash=%s FOR UPDATE', (row[0], expected)
        ).fetchone():
            return None
        return _new_session(db, row[0], 'sms')


def issue(provider: str, subject: str, *, password: str | None = None, invite: str = ''):
    initialize()
    password_hash = _password_hash(password, secrets.token_bytes(16)) if password else None
    with connect() as db:
        (uid,) = db.execute(
            '''INSERT INTO hollamuse_accounts (uid, provider, subject) VALUES (%s, %s, %s)
            ON CONFLICT (provider, subject) DO UPDATE SET subject=excluded.subject RETURNING uid''',
            ('hm_' + secrets.token_hex(16), provider, subject),
        ).fetchone()
        if os.getenv('HOLLAMUSE_DATABASE_DSN'):
            from database.hollamuse_postgres import create_profile

            create_profile(db, uid)
        if provider == 'sms':
            db.execute(
                """INSERT INTO hollamuse_login_preferences (uid, password_hash, invite_code) VALUES (%s,%s,%s)
                   ON CONFLICT (uid) DO UPDATE SET password_hash=COALESCE(excluded.password_hash,
                       hollamuse_login_preferences.password_hash)""",
                (uid, password_hash, invite or None),
            )
            if password_hash:
                db.execute('DELETE FROM hollamuse_sessions WHERE uid=%s', (uid,))
        return _new_session(db, uid, provider)


def _new_session(db, uid, provider):
    token = 'hm1_' + secrets.token_urlsafe(32)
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

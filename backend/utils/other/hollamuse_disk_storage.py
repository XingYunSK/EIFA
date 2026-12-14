"""Single-server object storage with transactional metadata and signed media URLs."""

from __future__ import annotations

import base64
import datetime
import hashlib
import hmac
import io
import ipaddress
import json
import mimetypes
import os
import sqlite3
import time
from contextlib import ExitStack, closing, contextmanager
from pathlib import Path, PurePosixPath
from typing import BinaryIO
from urllib.parse import quote, urlencode, urlsplit

import google_crc32c
from fastapi import FastAPI, HTTPException, Request
from google.api_core.exceptions import NotFound, PreconditionFailed
from starlette.background import BackgroundTask
from starlette.responses import Response, StreamingResponse

from utils.other.owned_paths import owned_scratch_path

_CHUNK_BYTES = 256 * 1024


def _object_name(value: str, *, bucket: bool = False) -> str:
    path = PurePosixPath(value)
    if (
        not value
        or value == '.'
        or path.is_absolute()
        or path.as_posix() != value
        or any(part in {'.', '..'} for part in path.parts)
        or '\\' in value
        or '\x00' in value
        or (bucket and '/' in value)
    ):
        raise ValueError('Invalid Hollamuse storage object name')
    return value


def _is_private_local_host(host: str | None) -> bool:
    if not host:
        return False
    if host.casefold() == 'localhost':
        return True
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return False
    return address.is_private and not address.is_loopback and not address.is_link_local


class HollamuseDiskStorage:
    """SQLite owns both object bytes and generations, including concurrent writes."""

    def __init__(self, root: Path, base_url: str, signing_key: str):
        parsed = urlsplit(base_url)
        if parsed.scheme not in {'http', 'https'} or not parsed.netloc or parsed.query or parsed.fragment:
            raise ValueError('HOLLAMUSE_STORAGE_BASE_URL must be an HTTP(S) URL without query or fragment')
        if len(signing_key.encode()) < 32:
            raise ValueError('HOLLAMUSE_STORAGE_SIGNING_KEY must contain at least 32 bytes')
        self.root = root.resolve()
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.base_url = base_url.rstrip('/')
        self._signing_key = signing_key.encode()
        self.database = self.root / 'hollamuse-objects.sqlite3'
        with self.connect() as connection:
            connection.execute('PRAGMA journal_mode=WAL')
            connection.execute('''CREATE TABLE IF NOT EXISTS objects (
                    generation INTEGER PRIMARY KEY AUTOINCREMENT,
                    bucket TEXT NOT NULL,
                    name TEXT NOT NULL,
                    data BLOB NOT NULL,
                    metadata TEXT,
                    content_type TEXT,
                    cache_control TEXT,
                    crc32c TEXT NOT NULL,
                    metageneration INTEGER NOT NULL DEFAULT 1,
                    UNIQUE(bucket, name)
                )''')

    @contextmanager
    def connect(self):
        with closing(sqlite3.connect(self.database, timeout=30, check_same_thread=False)) as connection:
            connection.row_factory = sqlite3.Row
            with connection:
                yield connection

    @classmethod
    def from_env(cls) -> 'HollamuseDiskStorage | None':
        provider = os.getenv('HOLLAMUSE_STORAGE_PROVIDER', '').strip()
        if provider and os.getenv('OMI_LOCAL_STORAGE_ROOT', '').strip():
            raise ValueError('Explicit storage providers conflict with local harness storage')
        if provider in {'', 'gcs'}:
            return None
        if provider != 'disk':
            raise ValueError('HOLLAMUSE_STORAGE_PROVIDER must be disk or gcs')
        root = os.getenv('HOLLAMUSE_STORAGE_ROOT', '').strip()
        url = os.getenv('HOLLAMUSE_STORAGE_BASE_URL', '').rstrip('/')
        parsed_url = urlsplit(url)
        local_http = os.getenv('HOLLAMUSE_LOCAL_DEV') == 'true' and _is_private_local_host(parsed_url.hostname)
        if not url.endswith('/hollamuse/media') or (
            parsed_url.scheme != 'https' and not (parsed_url.scheme == 'http' and local_http)
        ):
            raise ValueError(
                'HOLLAMUSE_STORAGE_BASE_URL must use HTTPS, except for an explicitly enabled private local development host'
            )
        if not root or not Path(root).is_absolute() or Path(root).resolve() == Path('/'):
            raise ValueError('HOLLAMUSE_STORAGE_ROOT must be an absolute directory below the filesystem root')
        return cls(
            Path(root),
            os.getenv('HOLLAMUSE_STORAGE_BASE_URL', ''),
            os.getenv('HOLLAMUSE_STORAGE_SIGNING_KEY', ''),
        )

    def bucket(self, name: str) -> 'HollamuseDiskBucket':
        return HollamuseDiskBucket(self, _object_name(name, bucket=True))

    get_bucket = bucket

    def list_blobs(self, bucket_name: str, *args, **kwargs):
        return self.bucket(bucket_name).list_blobs(*args, **kwargs)

    def signature(self, bucket: str, name: str, generation: int, expires: int) -> str:
        payload = json.dumps([bucket, name, generation, expires], separators=(',', ':')).encode()
        return hmac.new(self._signing_key, payload, hashlib.sha256).hexdigest()


class HollamuseDiskBucket:
    def __init__(self, client: HollamuseDiskStorage, name: str):
        self.client = client
        self.name = name

    def blob(self, name: str, generation: int | None = None) -> 'HollamuseDiskBlob':
        return HollamuseDiskBlob(self, _object_name(name), generation)

    def get_blob(self, name: str, **kwargs):
        blob = self.blob(name)
        try:
            blob.reload(**kwargs)
        except NotFound:
            return None
        return blob

    def list_blobs(self, prefix: str = '', **kwargs):
        # SQLite substr gives literal prefix semantics for names containing % or _.
        with self.client.connect() as connection:
            rows = connection.execute(
                'SELECT name, generation FROM objects WHERE bucket=? AND substr(name, 1, ?)=? ORDER BY name',
                (self.name, len(prefix), prefix),
            ).fetchall()
        blobs = []
        for row in rows:
            blob = self.blob(row['name'], row['generation'])
            try:
                blob.reload()
            except (NotFound, PreconditionFailed):
                continue
            blobs.append(blob)
        return blobs

    def copy_blob(self, blob, destination_bucket, new_name, *, if_generation_match=None, **kwargs):
        target = destination_bucket.blob(new_name)
        with blob.open('rb') as source:
            target.metadata = blob.metadata
            target.content_type = blob.content_type
            target.cache_control = blob.cache_control
            target.upload_from_file(source, if_generation_match=if_generation_match)
        return target


class HollamuseDiskBlob:
    def __init__(self, bucket: HollamuseDiskBucket, name: str, generation: int | None):
        self.bucket = bucket
        self.client = bucket.client
        self.name = name
        self._expected_generation = generation
        self.generation = generation
        self.metageneration = None
        self.metadata = None
        self.content_type = mimetypes.guess_type(name)[0]
        self.content_encoding = None
        self.cache_control = None
        self.size = None
        self.crc32c = None

    def _row(self, connection, expected=None):
        row = connection.execute(
            'SELECT generation, metadata, content_type, cache_control, length(data) AS size, crc32c, metageneration '
            'FROM objects WHERE bucket=? AND name=?',
            (self.bucket.name, self.name),
        ).fetchone()
        if row is None:
            raise NotFound('Hollamuse storage object not found')
        expected = self._expected_generation if expected is None else expected
        if expected is not None and row['generation'] != int(expected):
            raise PreconditionFailed('Hollamuse storage generation mismatch')
        return row

    def _load(self, row):
        self.generation = row['generation']
        self.metageneration = row['metageneration']
        self.metadata = json.loads(row['metadata']) if row['metadata'] is not None else None
        self.content_type = row['content_type']
        self.cache_control = row['cache_control']
        self.size = row['size']
        self.crc32c = row['crc32c']

    def reload(self, **kwargs):
        with self.client.connect() as connection:
            self._load(self._row(connection, kwargs.get('if_generation_match')))

    def exists(self, **kwargs):
        try:
            self.reload(**kwargs)
        except NotFound:
            return False
        return True

    def upload_from_file(self, source: BinaryIO, *, content_type=None, if_generation_match=None, **kwargs):
        start = source.tell()
        source.seek(0, io.SEEK_END)
        size = source.tell() - start
        source.seek(start)
        checksum = google_crc32c.Checksum()
        with self.client.connect() as connection:
            connection.execute('BEGIN IMMEDIATE')
            existing = connection.execute(
                'SELECT generation FROM objects WHERE bucket=? AND name=?', (self.bucket.name, self.name)
            ).fetchone()
            expected = self._expected_generation if if_generation_match is None else if_generation_match
            current = existing['generation'] if existing else 0
            if expected is not None and current != int(expected):
                raise PreconditionFailed('Hollamuse storage generation mismatch')
            connection.execute('DELETE FROM objects WHERE bucket=? AND name=?', (self.bucket.name, self.name))
            cursor = connection.execute(
                'INSERT INTO objects (bucket, name, data, metadata, content_type, cache_control, crc32c) '
                'VALUES (?, ?, zeroblob(?), ?, ?, ?, ?)',
                (
                    self.bucket.name,
                    self.name,
                    size,
                    json.dumps(self.metadata),
                    content_type or self.content_type,
                    self.cache_control,
                    '',
                ),
            )
            with connection.blobopen('objects', 'data', cursor.lastrowid, readonly=False) as output:
                remaining = size
                while remaining:
                    chunk = source.read(min(_CHUNK_BYTES, remaining))
                    if not chunk:
                        raise ValueError('Hollamuse storage source ended before its declared size')
                    output.write(chunk)
                    checksum.update(chunk)
                    remaining -= len(chunk)
            connection.execute(
                'UPDATE objects SET crc32c=? WHERE generation=?',
                (base64.b64encode(checksum.digest()).decode(), cursor.lastrowid),
            )
            self._load(self._row(connection, cursor.lastrowid))

    def upload_from_string(self, data, **kwargs):
        with io.BytesIO(data.encode() if isinstance(data, str) else data) as source:
            self.upload_from_file(source, **kwargs)

    def upload_from_filename(self, filename, **kwargs):
        with open(owned_scratch_path(filename), 'rb') as source:
            self.upload_from_file(source, **kwargs)

    @contextmanager
    def open(self, mode='rb', **kwargs):
        if mode == 'wb':
            import tempfile

            with tempfile.TemporaryFile() as output:
                yield output
                output.seek(0)
                self.upload_from_file(output, **kwargs)
            return
        if mode != 'rb':
            raise ValueError('Hollamuse storage supports rb and wb modes')
        with self.client.connect() as connection:
            connection.execute('BEGIN')
            row = self._row(connection, kwargs.get('if_generation_match'))
            self._load(row)
            with connection.blobopen('objects', 'data', row['generation'], readonly=True) as source:
                yield source

    def download_as_bytes(self, *, start=None, end=None, **kwargs):
        if (start is not None and start < 0) or (end is not None and end < (start or 0)):
            raise ValueError('Invalid Hollamuse storage byte range')
        with self.open(**kwargs) as source:
            offset = start or 0
            source.seek(offset)
            return source.read() if end is None else source.read(end - offset + 1)

    def download_as_text(self, *, encoding='utf-8', **kwargs):
        return self.download_as_bytes(**kwargs).decode(encoding)

    def download_to_filename(self, filename, **kwargs):
        import shutil

        destination = Path(owned_scratch_path(filename))
        destination.parent.mkdir(parents=True, exist_ok=True)
        with self.open(**kwargs) as source, destination.open('wb') as output:
            shutil.copyfileobj(source, output, _CHUNK_BYTES)

    def compose(self, sources, *, if_generation_match=None, **kwargs):
        import shutil
        import tempfile

        with tempfile.TemporaryFile() as combined:
            for blob in sources:
                with blob.open() as source:
                    shutil.copyfileobj(source, combined, _CHUNK_BYTES)
            combined.seek(0)
            self.upload_from_file(combined, if_generation_match=if_generation_match)

    def patch(self, *, if_generation_match=None, if_metageneration_match=None, **kwargs):
        with self.client.connect() as connection:
            connection.execute('BEGIN IMMEDIATE')
            row = self._row(connection, if_generation_match)
            if if_metageneration_match is not None and row['metageneration'] != int(if_metageneration_match):
                raise PreconditionFailed('Hollamuse storage metadata generation mismatch')
            connection.execute(
                'UPDATE objects SET metadata=?, content_type=?, cache_control=?, metageneration=metageneration+1 '
                'WHERE generation=?',
                (json.dumps(self.metadata), self.content_type, self.cache_control, row['generation']),
            )
            self._load(self._row(connection, row['generation']))

    def delete(self, *, if_generation_match=None, if_metageneration_match=None, **kwargs):
        with self.client.connect() as connection:
            connection.execute('BEGIN IMMEDIATE')
            row = self._row(connection, if_generation_match)
            if if_metageneration_match is not None and row['metageneration'] != int(if_metageneration_match):
                raise PreconditionFailed('Hollamuse storage metadata generation mismatch')
            connection.execute('DELETE FROM objects WHERE generation=?', (row['generation'],))

    def generate_signed_url(self, *, expiration=datetime.timedelta(minutes=15), method='GET', **kwargs):
        if method not in {'GET', 'HEAD'}:
            raise ValueError('Hollamuse storage signs read requests only')
        self.reload()
        now = int(time.time())
        expires = (
            int(expiration.timestamp())
            if isinstance(expiration, datetime.datetime)
            else now + int(expiration.total_seconds())
        )
        if expires <= now:
            raise ValueError('Hollamuse storage URL expiration must be in the future')
        query = urlencode(
            {
                'generation': self.generation,
                'expires': expires,
                'signature': self.client.signature(self.bucket.name, self.name, self.generation, expires),
            }
        )
        return f'{self.client.base_url}/{quote(self.bucket.name, safe="")}/{quote(self.name, safe="/")}?{query}'

    @property
    def public_url(self):
        return self.generate_signed_url()


def hollamuse_media_app(client: HollamuseDiskStorage) -> FastAPI:
    """Serve private media with expiring, object-generation-bound bearer links."""
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    @app.api_route('/{bucket}/{name:path}', methods=['GET', 'HEAD'])
    def read_media(request: Request, bucket: str, name: str, generation: int, expires: int, signature: str):
        expected = client.signature(bucket, name, generation, expires)
        if expires <= int(time.time()) or not signature.isascii() or not hmac.compare_digest(signature, expected):
            raise HTTPException(403, 'Invalid or expired media link')
        try:
            blob = client.bucket(bucket).blob(name, generation)
            stream = ExitStack()
            source = stream.enter_context(blob.open())
        except (ValueError, NotFound, PreconditionFailed):
            raise HTTPException(404, 'Media not found') from None
        size = blob.size
        headers = {'Accept-Ranges': 'bytes', 'Cache-Control': 'private, no-store', 'ETag': f'"{generation}"'}
        start, end = 0, size - 1
        status = 200
        range_header = request.headers.get('range') if request.method == 'GET' else None
        if range_header and request.headers.get('if-range', headers['ETag']) == headers['ETag']:
            try:
                unit, value = range_header.split('=', 1)
                first, last = value.split('-', 1)
                if unit != 'bytes' or ',' in value or size == 0:
                    raise ValueError
                if first:
                    start = int(first)
                    end = min(int(last), size - 1) if last else size - 1
                else:
                    suffix = int(last)
                    if suffix <= 0:
                        raise ValueError
                    start = max(0, size - suffix)
                if start < 0 or start > end:
                    raise ValueError
            except ValueError:
                stream.close()
                return Response(status_code=416, headers={'Content-Range': f'bytes */{size}'})
            headers['Content-Range'] = f'bytes {start}-{end}/{size}'
            status = 206
        headers['Content-Length'] = str(end - start + 1)
        if request.method == 'HEAD':
            stream.close()
            return Response(headers=headers, media_type=blob.content_type or 'application/octet-stream')

        def chunks():
            try:
                source.seek(start)
                remaining = end - start + 1
                while remaining:
                    chunk = source.read(min(_CHUNK_BYTES, remaining))
                    if not chunk:
                        break
                    remaining -= len(chunk)
                    yield chunk
            finally:
                stream.close()

        return StreamingResponse(
            chunks(),
            status_code=status,
            headers=headers,
            media_type=blob.content_type or 'application/octet-stream',
            background=BackgroundTask(stream.close),
        )

    return app

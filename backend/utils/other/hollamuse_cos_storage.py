"""Tencent COS storage adapter for the Hollamuse single-server deployment.

Logical GCS bucket names are stored as key prefixes inside one private COS
bucket. Signed playback URLs remain on the API host so the COS credentials
never reach clients.
"""

from __future__ import annotations

import base64
import datetime
import hashlib
import hmac
import io
import json
import mimetypes
import os
import tempfile
import threading
import time
from contextlib import contextmanager
from pathlib import Path, PurePosixPath
from typing import BinaryIO
from urllib.parse import quote, urlencode, urlsplit

import google_crc32c
from fastapi import FastAPI, HTTPException, Request
from google.api_core.exceptions import PreconditionFailed
from google.cloud.exceptions import NotFound
from starlette.background import BackgroundTask
from starlette.responses import Response, StreamingResponse

from utils.other.owned_paths import owned_scratch_path

_CHUNK_BYTES = 256 * 1024
_GENERATION_KEY = '_hollamuse_generation'
_METAGENERATION_KEY = '_hollamuse_metageneration'
_CRC32C_KEY = '_hollamuse_crc32c'
_OBJECT_LOCKS = tuple(threading.RLock() for _ in range(257))
_GENERATION_LOCK = threading.Lock()
_LAST_GENERATION = 0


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
        raise ValueError('Invalid Hollamuse COS object name')
    return value


def _new_generation() -> int:
    global _LAST_GENERATION
    with _GENERATION_LOCK:
        _LAST_GENERATION = max(time.time_ns(), _LAST_GENERATION + 1)
        return _LAST_GENERATION


def _is_missing(error: Exception) -> bool:
    response = getattr(error, 'response', {})
    code = str(response.get('Error', {}).get('Code', ''))
    status = response.get('ResponseMetadata', {}).get('HTTPStatusCode')
    return status == 404 or code in {'NoSuchKey', 'NotFound', '404'}


def _is_precondition(error: Exception) -> bool:
    response = getattr(error, 'response', {})
    code = str(response.get('Error', {}).get('Code', ''))
    status = response.get('ResponseMetadata', {}).get('HTTPStatusCode')
    return status in {409, 412} or code in {'PreconditionFailed', 'ConditionalRequestConflict', '412'}


class HollamuseCosStorage:
    """S3-compatible client configured for Tencent COS."""

    def __init__(self, client, bucket_name: str, region: str, base_url: str, signing_key: str, *, prefix: str = ''):
        parsed = urlsplit(base_url)
        if parsed.scheme not in {'http', 'https'} or not parsed.netloc or parsed.query or parsed.fragment:
            raise ValueError('HOLLAMUSE_STORAGE_BASE_URL must be an HTTP(S) URL without query or fragment')
        if not base_url.rstrip('/').endswith('/hollamuse/media'):
            raise ValueError('HOLLAMUSE_STORAGE_BASE_URL must end in /hollamuse/media')
        if len(signing_key.encode()) < 32:
            raise ValueError('HOLLAMUSE_STORAGE_SIGNING_KEY must contain at least 32 bytes')
        self.s3 = client
        self.bucket_name = _object_name(bucket_name, bucket=True)
        prefix = prefix.strip().strip('/')
        self._prefix = _object_name(prefix) + '/' if prefix else ''
        self.region = region
        self.base_url = base_url.rstrip('/')
        self._signing_key = signing_key.encode()

    @classmethod
    def from_env(cls) -> 'HollamuseCosStorage | None':
        provider = os.getenv('HOLLAMUSE_STORAGE_PROVIDER', '').strip().lower()
        if provider and os.getenv('OMI_LOCAL_STORAGE_ROOT', '').strip():
            raise ValueError('Explicit storage providers conflict with local harness storage')
        if provider in {'', 'gcs', 'disk'}:
            return None
        if provider != 'cos':
            raise ValueError('HOLLAMUSE_STORAGE_PROVIDER must be gcs, disk, or cos')

        access_key = os.getenv('HOLLAMUSE_COS_SECRET_ID', '').strip()
        secret_key = os.getenv('HOLLAMUSE_COS_SECRET_KEY', '').strip()
        region = os.getenv('HOLLAMUSE_COS_REGION', '').strip()
        bucket = os.getenv('HOLLAMUSE_COS_BUCKET', '').strip()
        endpoint = os.getenv('HOLLAMUSE_COS_ENDPOINT', '').strip()
        missing = [
            name
            for name, value in (
                ('HOLLAMUSE_COS_SECRET_ID', access_key),
                ('HOLLAMUSE_COS_SECRET_KEY', secret_key),
                ('HOLLAMUSE_COS_REGION', region),
                ('HOLLAMUSE_COS_BUCKET', bucket),
            )
            if not value
        ]
        if missing:
            raise ValueError(f"COS storage requires: {', '.join(missing)}")

        import boto3
        from botocore.config import Config

        endpoint = endpoint or f'https://cos.{region}.myqcloud.com'
        parsed_endpoint = urlsplit(endpoint)
        if parsed_endpoint.scheme != 'https' or not parsed_endpoint.netloc:
            raise ValueError('HOLLAMUSE_COS_ENDPOINT must be an HTTPS endpoint')
        client = boto3.client(
            's3',
            endpoint_url=endpoint,
            region_name=region,
            aws_access_key_id=access_key,
            aws_secret_access_key=secret_key,
            config=Config(s3={'addressing_style': 'virtual'}, retries={'max_attempts': 4, 'mode': 'standard'}),
        )
        try:
            client.head_bucket(Bucket=bucket)
        except Exception as error:
            raise RuntimeError('Hollamuse COS bucket is unreachable or credentials lack bucket access') from error
        try:
            versioning = client.get_bucket_versioning(Bucket=bucket)
        except Exception as error:
            raise RuntimeError('Hollamuse COS bucket versioning state could not be checked') from error
        if versioning.get('Status') == 'Enabled':
            raise RuntimeError('Hollamuse COS bucket versioning must be disabled for permanent deletion semantics')
        return cls(
            client,
            bucket,
            region,
            os.getenv('HOLLAMUSE_STORAGE_BASE_URL', ''),
            os.getenv('HOLLAMUSE_STORAGE_SIGNING_KEY', ''),
            prefix=os.getenv('HOLLAMUSE_COS_PREFIX', ''),
        )

    def bucket(self, name: str) -> 'HollamuseCosBucket':
        return HollamuseCosBucket(self, _object_name(name, bucket=True))

    get_bucket = bucket

    def _key(self, bucket: str, name: str) -> str:
        return f'{self._prefix}{bucket}/{name}'

    def _lock(self, bucket: str, name: str):
        index = int.from_bytes(hashlib.sha256(f'{bucket}/{name}'.encode()).digest()[:4], 'big') % len(_OBJECT_LOCKS)
        return _OBJECT_LOCKS[index]

    def signature(self, bucket: str, name: str, generation: int, expires: int) -> str:
        payload = json.dumps([self._prefix + bucket, name, generation, expires], separators=(',', ':')).encode()
        return hmac.new(self._signing_key, payload, hashlib.sha256).hexdigest()

    def head(self, bucket: str, name: str) -> dict:
        try:
            return self.s3.head_object(Bucket=self.bucket_name, Key=self._key(bucket, name))
        except Exception as error:
            if _is_missing(error):
                raise NotFound('Hollamuse COS object not found') from error
            raise

    def get(self, bucket: str, name: str, *, generation: int | None = None, byte_range: str | None = None):
        blob = self.bucket(bucket).blob(name, generation)
        blob.reload()
        kwargs = {'Bucket': self.bucket_name, 'Key': self._key(bucket, name), 'IfMatch': blob._etag}
        if byte_range:
            kwargs['Range'] = byte_range
        try:
            return self.s3.get_object(**kwargs)
        except Exception as error:
            if _is_missing(error):
                raise NotFound('Hollamuse COS object not found') from error
            if _is_precondition(error):
                raise PreconditionFailed('Hollamuse COS generation changed') from error
            raise


class HollamuseCosBucket:
    def __init__(self, client: HollamuseCosStorage, name: str):
        self.client = client
        self.name = name
        self.location = client.region
        self.versioning_enabled = False
        self.soft_delete_policy = type('Policy', (), {'retention_duration_seconds': 0})()

    def blob(self, name: str, generation: int | None = None) -> 'HollamuseCosBlob':
        return HollamuseCosBlob(self, _object_name(name), generation)

    def get_blob(self, name: str, **kwargs):
        blob = self.blob(name)
        try:
            blob.reload(**kwargs)
        except NotFound:
            return None
        return blob

    def list_blobs(self, prefix: str = '', **kwargs):
        token = None
        output = []
        bucket_root = self.client._key(self.name, '')
        full_prefix = bucket_root + (prefix or '')
        while True:
            request = {'Bucket': self.client.bucket_name, 'Prefix': full_prefix, 'MaxKeys': 1000}
            if token:
                request['ContinuationToken'] = token
            try:
                page = self.client.s3.list_objects_v2(**request)
            except Exception as error:
                if _is_missing(error):
                    return output
                raise
            for item in page.get('Contents', []):
                full_key = item['Key']
                name = full_key.removeprefix(bucket_root)
                blob = self.blob(name)
                try:
                    blob.reload()
                except (NotFound, PreconditionFailed):
                    continue
                output.append(blob)
            if not page.get('IsTruncated'):
                return output
            token = page.get('NextContinuationToken')

    def reload(self, **_kwargs):
        return None

    def copy_blob(self, blob, destination_bucket, new_name, *, if_generation_match=None, **kwargs):
        target = destination_bucket.blob(new_name)
        with blob.open('rb') as source:
            target.metadata = blob.metadata
            target.content_type = blob.content_type
            target.cache_control = blob.cache_control
            target.upload_from_file(source, if_generation_match=if_generation_match)
        return target


class HollamuseCosBlob:
    def __init__(self, bucket: HollamuseCosBucket, name: str, generation: int | None):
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
        self.updated = None
        self._etag = None
        self._upload_metageneration = None

    def _load(self, head: dict):
        metadata = {str(key).lower(): str(value) for key, value in (head.get('Metadata') or {}).items()}
        try:
            generation = int(metadata.pop(_GENERATION_KEY))
            metageneration = int(metadata.pop(_METAGENERATION_KEY, '1'))
        except (KeyError, ValueError) as error:
            raise ValueError('COS object is missing Hollamuse generation metadata') from error
        self.generation = generation
        self.metageneration = metageneration
        self.metadata = metadata or None
        self.content_type = head.get('ContentType') or self.content_type
        self.content_encoding = head.get('ContentEncoding')
        self.cache_control = head.get('CacheControl')
        self.size = head.get('ContentLength')
        self.crc32c = metadata.pop(_CRC32C_KEY, None) or head.get('Metadata', {}).get(_CRC32C_KEY)
        self.updated = head.get('LastModified')
        self._etag = str(head.get('ETag', '')).strip('"')

    def reload(self, **_kwargs):
        try:
            head = self.client.head(self.bucket.name, self.name)
        except NotFound:
            raise
        self._load(head)
        expected = _kwargs.get('if_generation_match')
        if expected is None:
            expected = self._expected_generation
        if expected is not None and self.generation != int(expected):
            raise PreconditionFailed('Hollamuse COS generation mismatch')

    def exists(self, **kwargs):
        try:
            self.reload(**kwargs)
        except NotFound:
            return False
        return True

    def _upload_stream(self, source: BinaryIO, *, content_type=None, if_generation_match=None, generation=None):
        lock = self.client._lock(self.bucket.name, self.name)
        with lock:
            current = self.bucket.get_blob(self.name)
            if if_generation_match is not None:
                wanted = int(if_generation_match)
                actual = int(current.generation) if current is not None else 0
                if wanted != actual:
                    raise PreconditionFailed('Hollamuse COS generation mismatch')
            if current is not None and if_generation_match == 0:
                raise PreconditionFailed('Hollamuse COS object already exists')

            with tempfile.SpooledTemporaryFile(max_size=8 * 1024 * 1024, mode='w+b') as staged:
                checksum = google_crc32c.Checksum()
                while True:
                    data = source.read(_CHUNK_BYTES)
                    if not data:
                        break
                    staged.write(data)
                    checksum.update(data)
                staged.seek(0, io.SEEK_END)
                size = staged.tell()
                staged.seek(0)
                next_generation = int(generation) if generation is not None else _new_generation()
                metadata = {str(key).lower(): str(value) for key, value in (self.metadata or {}).items()}
                preserved_metageneration = self._upload_metageneration
                metageneration = (
                    int(preserved_metageneration)
                    if preserved_metageneration is not None
                    else (
                        int(current.metageneration or 1) + 1
                        if current is not None and next_generation == current.generation
                        else 1
                    )
                )
                metadata.update(
                    {
                        _GENERATION_KEY: str(next_generation),
                        _METAGENERATION_KEY: str(metageneration),
                        _CRC32C_KEY: base64.b64encode(checksum.digest()).decode('ascii'),
                    }
                )
                request = {
                    'Bucket': self.client.bucket_name,
                    'Key': self.client._key(self.bucket.name, self.name),
                    'Body': staged,
                    'ContentLength': size,
                    'Metadata': metadata,
                }
                if content_type or self.content_type:
                    request['ContentType'] = content_type or self.content_type
                if self.cache_control:
                    request['CacheControl'] = self.cache_control
                if self.content_encoding:
                    request['ContentEncoding'] = self.content_encoding
                try:
                    self.client.s3.put_object(**request)
                except Exception as error:
                    if _is_precondition(error):
                        raise PreconditionFailed('Hollamuse COS generation mismatch') from error
                    raise
            self._expected_generation = None
            self.reload()

    def upload_from_file(self, source: BinaryIO, *, content_type=None, if_generation_match=None, **kwargs):
        self._upload_metageneration = kwargs.pop('_hollamuse_metageneration', None)
        try:
            self._upload_stream(
                source,
                content_type=content_type,
                if_generation_match=if_generation_match,
                generation=kwargs.pop('_hollamuse_generation', None),
            )
        finally:
            self._upload_metageneration = None

    def upload_from_string(self, data, *, content_type=None, **kwargs):
        with io.BytesIO(data.encode() if isinstance(data, str) else data) as source:
            self.upload_from_file(source, content_type=content_type, **kwargs)

    def upload_from_filename(self, filename, **kwargs):
        with open(owned_scratch_path(filename), 'rb') as source:
            self.upload_from_file(source, **kwargs)

    @contextmanager
    def open(self, mode='rb', **kwargs):
        if mode == 'wb':
            with tempfile.SpooledTemporaryFile(max_size=8 * 1024 * 1024, mode='w+b') as output:
                yield output
                output.seek(0)
                self.upload_from_file(output, **kwargs)
            return
        if mode != 'rb':
            raise ValueError('Hollamuse COS supports rb and wb modes')
        result = self.client.get(
            self.bucket.name, self.name, generation=kwargs.get('if_generation_match', self._expected_generation)
        )
        body = result['Body']
        try:
            yield body
        finally:
            body.close()

    def download_as_bytes(self, *, start=None, end=None, **kwargs):
        byte_range = None
        if start is not None or end is not None:
            first = max(0, int(start or 0))
            byte_range = f'bytes={first}-{int(end) if end is not None else ""}'
        result = self.client.get(
            self.bucket.name,
            self.name,
            generation=kwargs.get('if_generation_match', self._expected_generation),
            byte_range=byte_range,
        )
        try:
            return result['Body'].read()
        finally:
            result['Body'].close()

    def download_as_text(self, *, encoding='utf-8', **kwargs):
        return self.download_as_bytes(**kwargs).decode(encoding)

    def download_to_filename(self, filename, **kwargs):
        destination = Path(owned_scratch_path(filename))
        destination.parent.mkdir(parents=True, exist_ok=True)
        result = self.client.get(
            self.bucket.name,
            self.name,
            generation=kwargs.get('if_generation_match', self._expected_generation),
        )
        try:
            with destination.open('wb') as output:
                while data := result['Body'].read(_CHUNK_BYTES):
                    output.write(data)
        finally:
            result['Body'].close()

    def compose(self, sources, *, if_generation_match=None, **kwargs):
        with tempfile.TemporaryFile() as combined:
            for blob in sources:
                with blob.open('rb') as source:
                    while data := source.read(_CHUNK_BYTES):
                        combined.write(data)
            combined.seek(0)
            self.upload_from_file(combined, if_generation_match=if_generation_match)

    def patch(self, *, if_generation_match=None, if_metageneration_match=None, **kwargs):
        self.reload(if_generation_match=if_generation_match or self._expected_generation)
        if if_metageneration_match is not None and self.metageneration != int(if_metageneration_match):
            raise PreconditionFailed('Hollamuse COS metadata generation mismatch')
        body = self.download_as_bytes(if_generation_match=self.generation)
        self.metadata = self.metadata or {}
        self._upload_metageneration = int(self.metageneration or 1) + 1
        try:
            self._upload_stream(
                io.BytesIO(body),
                content_type=self.content_type,
                if_generation_match=self.generation,
                generation=self.generation,
            )
        finally:
            self._upload_metageneration = None

    def delete(self, *, if_generation_match=None, if_metageneration_match=None, **kwargs):
        lock = self.client._lock(self.bucket.name, self.name)
        with lock:
            self.reload(if_generation_match=if_generation_match)
            if if_metageneration_match is not None and self.metageneration != int(if_metageneration_match):
                raise PreconditionFailed('Hollamuse COS metadata generation mismatch')
            try:
                self.client.s3.delete_object(
                    Bucket=self.client.bucket_name,
                    Key=self.client._key(self.bucket.name, self.name),
                )
            except Exception as error:
                if _is_missing(error):
                    raise NotFound('Hollamuse COS object not found') from error
                raise

    def generate_signed_url(self, *, expiration=datetime.timedelta(minutes=15), method='GET', **_kwargs):
        if method not in {'GET', 'HEAD'}:
            raise ValueError('Hollamuse COS signs read requests only')
        self.reload()
        now = int(time.time())
        expires = (
            int(expiration.timestamp())
            if isinstance(expiration, datetime.datetime)
            else now + int(expiration.total_seconds())
        )
        if expires <= now:
            raise ValueError('Hollamuse COS URL expiration must be in the future')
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

    def make_public(self, **_kwargs):
        return None


def hollamuse_cos_media_app(client: HollamuseCosStorage) -> FastAPI:
    """Serve private COS objects through signed, generation-bound API URLs."""
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    @app.api_route('/{bucket}/{name:path}', methods=['GET', 'HEAD'])
    def read_media(request: Request, bucket: str, name: str, generation: int, expires: int, signature: str):
        expected = client.signature(bucket, name, generation, expires)
        if expires <= int(time.time()) or not signature.isascii() or not hmac.compare_digest(signature, expected):
            raise HTTPException(403, 'Invalid or expired media link')
        try:
            blob = client.bucket(bucket).blob(name, generation)
            blob.reload()
            size = int(blob.size or 0)
            start, end = 0, size - 1
            range_header = request.headers.get('range') if request.method == 'GET' else None
            range_applied = False
            if range_header and request.headers.get('if-range', f'"{generation}"') == f'"{generation}"':
                range_applied = True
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
                    return Response(status_code=416, headers={'Content-Range': f'bytes */{size}'})
            result = None
            if request.method == 'GET':
                result = client.get(
                    bucket,
                    name,
                    generation=generation,
                    byte_range=f'bytes={start}-{end}' if range_header else None,
                )
        except (ValueError, NotFound, PreconditionFailed):
            raise HTTPException(404, 'Media not found') from None
        headers = {
            'Accept-Ranges': 'bytes',
            'Cache-Control': 'private, no-store',
            'ETag': f'"{generation}"',
            'Content-Length': str(max(0, end - start + 1)),
        }
        status = 206 if range_applied else 200
        if status == 206:
            headers['Content-Range'] = f'bytes {start}-{end}/{size}'
        if request.method == 'HEAD':
            return Response(
                status_code=200, headers=headers, media_type=blob.content_type or 'application/octet-stream'
            )
        body = result['Body']

        def chunks():
            try:
                while data := body.read(_CHUNK_BYTES):
                    yield data
            finally:
                body.close()

        return StreamingResponse(
            chunks(),
            status_code=status,
            headers=headers,
            media_type=blob.content_type or 'application/octet-stream',
            background=BackgroundTask(body.close),
        )

    return app

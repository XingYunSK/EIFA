"""COS storage contract tests with an in-memory S3-compatible transport."""

import datetime
import hashlib
import io
from urllib.parse import urlsplit

import pytest
from fastapi.testclient import TestClient
from google.api_core.exceptions import PreconditionFailed

from scripts import migrate_hollamuse_disk_to_cos as migration
from utils.other.hollamuse_cos_storage import HollamuseCosStorage, hollamuse_cos_media_app
from utils.other.hollamuse_disk_storage import HollamuseDiskStorage


class MemoryS3:
    def __init__(self):
        self.objects = {}

    def head_bucket(self, **_kwargs):
        return {}

    def get_bucket_versioning(self, **_kwargs):
        return {}

    def head_object(self, *, Key, **_kwargs):
        item = self.objects.get(Key)
        if item is None:
            raise FakeClientError(404)
        return self._head(item)

    @staticmethod
    def _head(item):
        return {
            'ContentLength': len(item['body']),
            'Metadata': dict(item['metadata']),
            'ContentType': item['content_type'],
            'CacheControl': item['cache_control'],
            'ETag': f'"{item["etag"]}"',
            'LastModified': datetime.datetime.now(datetime.timezone.utc),
        }

    def put_object(self, *, Key, Body, Metadata, ContentType=None, CacheControl=None, **_kwargs):
        body = Body.read()
        etag = hashlib.md5(body).hexdigest()
        self.objects[Key] = {
            'body': body,
            'metadata': dict(Metadata),
            'content_type': ContentType or 'application/octet-stream',
            'cache_control': CacheControl,
            'etag': etag,
        }
        return {'ETag': f'"{etag}"'}

    def get_object(self, *, Key, IfMatch=None, Range=None, **_kwargs):
        item = self.objects.get(Key)
        if item is None:
            raise FakeClientError(404)
        if IfMatch and IfMatch.strip('"') != item['etag']:
            raise FakeClientError(412)
        body = item['body']
        if Range:
            value = Range.removeprefix('bytes=')
            first, last = value.split('-', 1)
            start = int(first or 0)
            end = int(last) if last else len(body) - 1
            body = body[start : end + 1]
        return {'Body': io.BytesIO(body)}

    def delete_object(self, *, Key, **_kwargs):
        self.objects.pop(Key, None)
        return {}

    def list_objects_v2(self, *, Prefix, **_kwargs):
        return {
            'Contents': [
                {'Key': key, 'Size': len(item['body'])}
                for key, item in sorted(self.objects.items())
                if key.startswith(Prefix)
            ],
            'IsTruncated': False,
        }


class FakeClientError(Exception):
    def __init__(self, status):
        self.response = {
            'ResponseMetadata': {'HTTPStatusCode': status},
            'Error': {'Code': str(status)},
        }


@pytest.fixture(params=['', '/eifa/prod/'])
def cos(request):
    return HollamuseCosStorage(
        MemoryS3(),
        'private-1234567890',
        'ap-shanghai',
        'https://audio.hollamuse.test/hollamuse/media',
        's' * 32,
        prefix=request.param,
    )


def test_cos_upload_download_metadata_and_create_only(cos):
    blob = cos.bucket('hollamuse-recordings').blob('owner/session.opus')
    blob.metadata = {'codec': 'opus', 'capture': 'es100'}
    blob.cache_control = 'private, no-store'
    blob.upload_from_string(b'audio-bytes', content_type='audio/ogg', if_generation_match=0)

    assert blob.generation > 0
    assert blob.download_as_bytes(if_generation_match=blob.generation) == b'audio-bytes'
    assert blob.metadata == {'codec': 'opus', 'capture': 'es100'}
    assert blob.content_type == 'audio/ogg'
    assert blob.cache_control == 'private, no-store'
    assert blob.crc32c
    with pytest.raises(PreconditionFailed):
        cos.bucket('hollamuse-recordings').blob('owner/session.opus').upload_from_string(
            b'other', if_generation_match=0
        )


def test_cos_generation_guards_and_metadata_patch(cos):
    blob = cos.bucket('audio').blob('owner/clip.wav')
    blob.upload_from_string(b'first')
    generation = blob.generation
    blob.metadata = {'speaker': 'owner'}
    blob.patch(if_generation_match=generation, if_metageneration_match=1)
    assert blob.generation == generation
    assert blob.metageneration == 2
    assert blob.download_as_bytes(if_generation_match=generation) == b'first'

    blob.upload_from_string(b'replacement', if_generation_match=generation)
    with pytest.raises(PreconditionFailed):
        cos.bucket('audio').blob('owner/clip.wav', generation).download_as_bytes()
    with pytest.raises(PreconditionFailed):
        cos.bucket('audio').blob('owner/clip.wav', generation).delete()


def test_cos_signed_media_ranges_and_stale_link(cos):
    blob = cos.bucket('audio').blob('owner/clip.wav')
    blob.upload_from_string(b'0123456789', content_type='audio/wav')
    signed = urlsplit(blob.generate_signed_url(expiration=datetime.timedelta(minutes=3)))
    media_path = signed.path.removeprefix('/hollamuse/media')
    path = f'{media_path}?{signed.query}'
    with TestClient(hollamuse_cos_media_app(cos)) as client:
        response = client.get(path, headers={'Range': 'bytes=2-5'})
        assert response.status_code == 206
        assert response.content == b'2345'
        assert response.headers['content-range'] == 'bytes 2-5/10'
        assert client.head(path).headers['content-length'] == '10'
        blob.upload_from_string(b'new bytes')
        assert client.get(path).status_code == 404


def test_disk_to_cos_migration_preserves_object_identity(cos, tmp_path, monkeypatch):
    disk = HollamuseDiskStorage(tmp_path / 'disk', 'https://audio.hollamuse.test/hollamuse/media', 's' * 32)
    source = disk.bucket('hollamuse-recordings').blob('owner/clip.opus')
    source.metadata = {'codec': 'opus'}
    source.cache_control = 'private, no-store'
    source.upload_from_string(b'previous-recording', content_type='application/octet-stream')
    generation = source.generation

    monkeypatch.setattr(HollamuseCosStorage, 'from_env', classmethod(lambda cls: cos))
    copied, size = migration.migrate(disk.database, dry_run=False)
    assert (copied, size) == (1, len(b'previous-recording'))
    migrated = cos.bucket(source.bucket.name).get_blob(source.name)
    assert migrated.generation == generation
    assert migrated.metageneration == source.metageneration
    assert migrated.download_as_bytes() == b'previous-recording'

    copied, size = migration.migrate(disk.database, dry_run=False)
    assert (copied, size) == (0, 0)


def test_cos_prefix_from_env_isolates_objects(monkeypatch):
    import boto3

    transport = MemoryS3()
    monkeypatch.setattr(boto3, 'client', lambda *args, **kwargs: transport)
    monkeypatch.delenv('OMI_LOCAL_STORAGE_ROOT', raising=False)
    for key, value in {
        'STORAGE_PROVIDER': 'cos',
        'STORAGE_BASE_URL': 'https://audio.test/hollamuse/media',
        'STORAGE_SIGNING_KEY': 's' * 32,
        'COS_BUCKET': 'private-1234567890',
        'COS_REGION': 'ap-shanghai',
        'COS_ENDPOINT': '',
        'COS_SECRET_ID': 'test',
        'COS_SECRET_KEY': 'test',
        'COS_PREFIX': '',
    }.items():
        monkeypatch.setenv('HOLLAMUSE_' + key, value)
    root = HollamuseCosStorage.from_env()
    original = root.bucket('audio').blob('owner/clip.wav')
    original.upload_from_string(b'original')
    monkeypatch.setenv('HOLLAMUSE_COS_PREFIX', ' /eifa/prod/ ')
    client = HollamuseCosStorage.from_env()
    bucket = client.bucket('audio')
    assert bucket.list_blobs() == []
    clip = bucket.blob(original.name)
    clip.upload_from_string(b'copy')
    assert set(transport.objects) == {'audio/owner/clip.wav', 'eifa/prod/audio/owner/clip.wav'}
    assert [item.name for item in bucket.list_blobs()] == [original.name]
    assert [item.name for item in bucket.list_blobs(prefix='owner/')] == [original.name]
    assert bucket.list_blobs(prefix='other/') == []
    assert client.signature('audio', original.name, 1, 2) != root.signature('audio', original.name, 1, 2)
    clip.delete()
    assert bucket.list_blobs() == []
    assert original.download_as_bytes() == b'original'
    monkeypatch.setenv('HOLLAMUSE_COS_PREFIX', 'eifa/../prod')
    with pytest.raises(ValueError):
        HollamuseCosStorage.from_env()

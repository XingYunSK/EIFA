"""Single-server audio custody and playback must survive retries and stale links."""

import datetime
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import urlsplit

import pytest
from fastapi.testclient import TestClient
from google.api_core.exceptions import NotFound, PreconditionFailed

from utils.other.hollamuse_disk_storage import HollamuseDiskStorage, hollamuse_media_app


@pytest.fixture
def storage(tmp_path):
    return HollamuseDiskStorage(tmp_path / 'storage', 'https://audio.hollamuse.test', 's' * 32)


def test_recording_survives_restart_and_metadata_update(storage):
    blob = storage.bucket('hollamuse-recordings').blob('owner/录音.wav')
    blob.metadata = {'codec': 'opus', 'session': '123'}
    blob.upload_from_string(b'audio', content_type='audio/wav', if_generation_match=0)
    generation = blob.generation
    restarted = HollamuseDiskStorage(storage.root, storage.base_url, 's' * 32)
    copy = restarted.bucket(blob.bucket.name).get_blob(blob.name)
    assert copy.download_as_bytes() == b'audio'
    assert copy.metadata == blob.metadata
    assert copy.size == 5
    assert copy.crc32c
    copy.metadata = {'codec': 'opus', 'saved': True}
    copy.patch(if_generation_match=generation, if_metageneration_match=1)
    assert copy.generation == generation
    assert copy.metageneration == 2
    with pytest.raises(PreconditionFailed):
        blob.patch(if_metageneration_match=1)


def test_retry_and_concurrent_create_preserve_first_recording(storage):
    def create(payload):
        blob = storage.bucket('hollamuse-recordings').blob('owner/session.bin')
        try:
            blob.upload_from_string(payload, if_generation_match=0)
            return payload
        except PreconditionFailed:
            return None

    with ThreadPoolExecutor(max_workers=2) as pool:
        winners = list(pool.map(create, [b'first', b'second']))
    assert sum(value is not None for value in winners) == 1
    blob = storage.bucket('hollamuse-recordings').get_blob('owner/session.bin')
    assert blob.download_as_bytes() == next(value for value in winners if value is not None)
    old_generation = blob.generation
    pinned = blob.bucket.blob(blob.name, old_generation)
    blob.upload_from_string(b'replacement', if_generation_match=old_generation)
    assert blob.generation > old_generation
    with pytest.raises(PreconditionFailed):
        pinned.download_as_bytes()
    with pytest.raises(PreconditionFailed):
        pinned.delete()


def test_failed_stream_write_rolls_back_existing_recording(storage):
    import io

    blob = storage.bucket('hollamuse-recordings').blob('owner/session.bin')
    blob.upload_from_string(b'original')
    generation = blob.generation

    class BrokenSource(io.BytesIO):
        def read(self, *_args):
            raise OSError('interrupted read')

    with pytest.raises(OSError):
        blob.upload_from_file(BrokenSource(b'new bytes'))
    blob.reload()
    assert blob.generation == generation
    assert blob.download_as_bytes() == b'original'


def test_signed_playback_supports_ranges_and_rejects_tampering(storage):
    blob = storage.bucket('hollamuse-recordings').blob('owner/语音.wav')
    blob.upload_from_string(b'0123456789', content_type='audio/wav')
    url = urlsplit(blob.generate_signed_url())
    path = url.path + '?' + url.query
    with TestClient(hollamuse_media_app(storage)) as client:
        response = client.get(path)
        assert response.status_code == 200
        assert response.content == b'0123456789'
        assert response.headers['cache-control'] == 'private, no-store'
        assert client.head(path).headers['content-length'] == '10'
        response = client.get(path, headers={'Range': 'bytes=2-5'})
        assert response.status_code == 206
        assert response.content == b'2345'
        assert response.headers['content-range'] == 'bytes 2-5/10'
        assert client.get(path, headers={'Range': 'bytes=-3'}).content == b'789'
        assert client.get(path, headers={'Range': 'bytes=100-'}).status_code == 416
        assert client.get(path.replace('owner/', 'other/')).status_code == 403
        blob.upload_from_string(b'new audio')
        assert client.get(path).status_code == 404


def test_expired_link_and_missing_signature_are_rejected(storage, monkeypatch):
    import utils.other.hollamuse_disk_storage as module

    blob = storage.bucket('audio').blob('user/clip.wav')
    blob.upload_from_string(b'clip')
    monkeypatch.setattr(module.time, 'time', lambda: 1000)
    url = urlsplit(blob.generate_signed_url(expiration=datetime.timedelta(seconds=1)))
    monkeypatch.setattr(module.time, 'time', lambda: 1001)
    with TestClient(hollamuse_media_app(storage)) as client:
        assert client.get(url.path + '?' + url.query).status_code == 403
        assert client.get(url.path).status_code == 422


def test_copy_listing_and_delete_use_literal_prefixes(storage):
    bucket = storage.bucket('audio')
    source = bucket.blob('owner/1_%/clip')
    source.metadata = {'source': 'es100'}
    source.upload_from_string(b'voice')
    bucket.blob('owner/1_other/clip').upload_from_string(b'other')
    copy = bucket.copy_blob(source, bucket, 'owner/copied', if_generation_match=0)
    assert copy.download_as_bytes() == b'voice'
    assert copy.metadata == source.metadata
    assert [item.name for item in bucket.list_blobs(prefix='owner/1_%/')] == [source.name]
    generation = copy.generation
    copy.delete(if_generation_match=generation)
    assert not copy.exists()
    assert bucket.get_blob(copy.name) is None
    with pytest.raises(NotFound):
        copy.download_as_bytes()


def test_provider_configuration_is_explicit(tmp_path, monkeypatch):
    from utils.other.local_storage import create_storage_client

    monkeypatch.setenv('HOLLAMUSE_STORAGE_PROVIDER', 'disk')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_ROOT', str(tmp_path / 'audio'))
    monkeypatch.delenv('HOLLAMUSE_LOCAL_DEV', raising=False)
    monkeypatch.setenv('HOLLAMUSE_STORAGE_BASE_URL', 'https://api.hollamuse.test/hollamuse/media')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_SIGNING_KEY', 'k' * 32)
    monkeypatch.delenv('OMI_LOCAL_STORAGE_ROOT', raising=False)
    assert isinstance(create_storage_client(), HollamuseDiskStorage)
    monkeypatch.setenv('HOLLAMUSE_STORAGE_BASE_URL', 'http://192.168.0.42:8080/hollamuse/media')
    with pytest.raises(ValueError):
        create_storage_client()
    monkeypatch.setenv('HOLLAMUSE_LOCAL_DEV', 'true')
    assert isinstance(create_storage_client(), HollamuseDiskStorage)
    monkeypatch.setenv('HOLLAMUSE_LOCAL_DEV', 'false')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_BASE_URL', 'https://api.hollamuse.test/hollamuse/media')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_SIGNING_KEY', 'short')
    with pytest.raises(ValueError):
        create_storage_client()
    monkeypatch.setenv('HOLLAMUSE_STORAGE_PROVIDER', 'unknown')
    with pytest.raises(ValueError):
        create_storage_client()


@pytest.mark.parametrize('name', ['../private', '/root', 'a/../b', 'a//b', 'a/./b', 'a\\b'])
def test_object_names_cannot_escape_storage(storage, name):
    with pytest.raises(ValueError):
        storage.bucket('audio').blob(name)


def test_bounded_download_and_composition_preserve_audio(storage):
    bucket = storage.bucket('hollamuse-audio')
    first = bucket.blob('owner/first')
    first.upload_from_string(b'012345')
    second = bucket.blob('owner/second')
    second.upload_from_string(b'6789')
    assert first.download_as_bytes(start=1, end=3) == b'123'
    combined = bucket.blob('owner/combined')
    combined.compose([first, second], if_generation_match=0)
    assert combined.download_as_bytes() == b'0123456789'
    with pytest.raises(PreconditionFailed):
        combined.compose([second], if_generation_match=0)


def test_recording_storage_helpers_use_signed_disk_links(storage, monkeypatch):
    from utils.other import storage as helpers

    monkeypatch.setattr(helpers, 'storage_client', storage)
    blob = storage.bucket('hollamuse-audio').blob('owner/session.wav')
    blob.upload_from_string(b'voice')
    url = helpers._get_signed_url(blob, 10)
    assert url.startswith(storage.base_url + '/hollamuse-audio/owner/session.wav?')
    assert helpers._blob_public_url(blob, blob.bucket.name, blob.name).startswith(storage.base_url)


def test_disk_writes_check_existing_account_deletion_fence(storage, monkeypatch):
    from contextlib import contextmanager
    from utils.other import storage as helpers

    entered = []

    @contextmanager
    def fence(uid):
        entered.append(uid)
        yield

    monkeypatch.setenv('OMI_ENV_STAGE', 'prod')
    monkeypatch.delenv('PROVIDER_MODE', raising=False)
    monkeypatch.setattr(helpers, 'external_write_fence', fence)
    with helpers.owner_storage_write_gate('owner', storage.bucket('hollamuse-audio')):
        pass
    assert entered == ['owner']


def test_sync_and_playback_through_mounted_media_api(tmp_path, monkeypatch):
    from fastapi import FastAPI
    from utils.other import storage as helpers

    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv('OMI_ENV_STAGE', 'local')
    monkeypatch.delenv('BUCKET_AUDIO_DERIVED', raising=False)
    monkeypatch.setattr(helpers, 'syncing_local_bucket', 'hollamuse-sync')
    monkeypatch.setattr(helpers, 'private_cloud_sync_bucket', 'hollamuse-recordings')
    storage = HollamuseDiskStorage(tmp_path / 'data', 'https://testserver/hollamuse/media', 's' * 32)
    monkeypatch.setattr(helpers, 'storage_client', storage)
    app = FastAPI()
    app.mount('/hollamuse/media', hollamuse_media_app(storage))
    from pathlib import Path

    recording = Path('syncing/owner/clip.wav')
    recording.parent.mkdir(parents=True)
    recording.write_bytes(b'voice')
    url = helpers.get_syncing_file_temporal_signed_url(str(recording))
    recording.unlink()
    assert helpers.prefetch_syncing_temporal_file(str(recording)).data == b'voice'
    assert helpers.download_syncing_temporal_file(str(recording), max_bytes=10)
    assert recording.read_bytes() == b'voice'
    helpers.upload_playback_artifact('owner', 'session', 'clip', b'playback')
    playback = helpers.get_playback_artifact_signed_url('owner', 'session', 'clip')
    with TestClient(app) as client:
        assert client.get(url).content == b'voice'
        assert client.get(playback).content == b'playback'
        helpers.delete_syncing_temporal_file(str(recording))
        assert client.get(url).status_code == 404

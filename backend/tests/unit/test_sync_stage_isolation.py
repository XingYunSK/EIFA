"""Sync state has exactly one explicit, known runtime stage."""

from unittest.mock import MagicMock

import pytest
from fastapi import Depends, FastAPI
from fastapi.testclient import TestClient

from database import sync_backfill_sequencer, sync_dead_letters, sync_jobs, sync_ledger
from utils.sync import backfill, backfill_cutover, stage as sync_stage, uid_sequencer


@pytest.mark.parametrize('value', [None, 'unexpected'], ids=['missing', 'unknown'])
def test_ambiguous_stage_retries_and_cannot_address_sync_state(monkeypatch, caplog, value):
    if value is None:
        monkeypatch.delenv('OMI_ENV_STAGE', raising=False)
    else:
        monkeypatch.setenv('OMI_ENV_STAGE', value)
    client = MagicMock()
    redis = MagicMock()
    fence = MagicMock()
    monkeypatch.setattr(backfill_cutover, 'r', redis)
    monkeypatch.setattr(uid_sequencer, 'get_sync_ledger_fence_mode', fence)

    for operation in (
        lambda: sync_jobs._key('sync_job:job'),
        lambda: backfill._key('sync_backfill:inflight:user'),
        lambda: backfill_cutover._key('sync_backfill:uid_sequencer:direct:user'),
        lambda: backfill_cutover.quiet_remaining('user'),
        lambda: sync_ledger._ledger_ref(client, 'user', 'content'),
        lambda: sync_dead_letters._doc_ref(client, 'job'),
        sync_backfill_sequencer.enabled,
        uid_sequencer.sweep,
        uid_sequencer.production_fence_mode,
        lambda: uid_sequencer.foreign_delivery({'lane': 'backfill'}),
    ):
        with pytest.raises(sync_stage.InvalidSyncStage):
            operation()
    assert client.mock_calls == []
    assert redis.mock_calls == []
    fence.assert_not_called()
    assert 'event=sync_runtime_stage outcome=invalid_config' in caplog.text

    app = FastAPI(dependencies=[Depends(sync_stage.require_http_stage)])

    @app.post('/sync-probe')
    def probe():
        raise AssertionError('ambiguous stage reached the handler')

    response = TestClient(app).post('/sync-probe')
    assert response.status_code == 503


@pytest.mark.parametrize('value', ['prod', 'dev', 'local', 'offline'])
def test_known_stages_choose_only_their_own_names(monkeypatch, value):
    monkeypatch.setenv('OMI_ENV_STAGE', value)
    expected_key = 'sync_job:job' if value == 'prod' else f'{value}:sync_job:job'
    expected_collection = 'sync_content_ledger' if value == 'prod' else f'sync_content_ledger_{value}'
    assert sync_stage.current_stage() == value
    assert sync_jobs._key('sync_job:job') == expected_key
    assert backfill._key('sync_job:job') == expected_key
    assert backfill_cutover._key('sync_job:job') == expected_key
    client = MagicMock()
    sync_ledger._ledger_ref(client, 'user', 'content')
    assert client.collection('users').document('user').collection.call_args.args == (expected_collection,)
    sync_dead_letters._doc_ref(client, 'job')
    expected_dead_letters = 'sync_dead_letters' if value == 'prod' else f'sync_dead_letters_{value}'
    assert client.collection.call_args.args == (expected_dead_letters,)
    assert uid_sequencer.foreign_delivery({'lane': 'backfill'}) is (value != 'prod')
    assert sync_backfill_sequencer.production_stage() is (value == 'prod')
    assert sync_stage.require_http_stage() is None


@pytest.mark.parametrize(
    'key,invalid',
    [
        ('OMI_ENV_STAGE', 'prod'),
        ('OMI_ENV_STAGE', 'dev'),
        ('OMI_ENV_STAGE', 'offline'),
        ('HOLLAMUSE_LOCAL_SYNC', '0'),
        ('HOLLAMUSE_AUTH_PROVIDER', 'firebase'),
        ('HOLLAMUSE_DATABASE_DSN', ''),
        ('HOLLAMUSE_STORAGE_PROVIDER', 'gcs'),
        ('HOLLAMUSE_STORAGE_ROOT', ''),
    ],
)
def test_local_hollamuse_sync_requires_explicit_single_host_stack(monkeypatch, key, invalid):
    monkeypatch.setenv('OMI_ENV_STAGE', 'local')
    monkeypatch.setenv('HOLLAMUSE_LOCAL_SYNC', '1')
    monkeypatch.setenv('HOLLAMUSE_AUTH_PROVIDER', 'postgres')
    monkeypatch.setenv('HOLLAMUSE_DATABASE_DSN', 'host=accounts')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_PROVIDER', 'disk')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_ROOT', '/var/lib/hollamuse')
    assert sync_stage.local_hollamuse_sync()
    monkeypatch.setenv(key, invalid)
    assert not sync_stage.local_hollamuse_sync()
    monkeypatch.delenv(key)
    assert not sync_stage.local_hollamuse_sync()


def test_local_hollamuse_sync_supports_cos_storage(monkeypatch):
    monkeypatch.setenv('OMI_ENV_STAGE', 'local')
    monkeypatch.setenv('HOLLAMUSE_LOCAL_SYNC', '1')
    monkeypatch.setenv('HOLLAMUSE_AUTH_PROVIDER', 'postgres')
    monkeypatch.setenv('HOLLAMUSE_DATABASE_DSN', 'host=accounts')
    monkeypatch.setenv('HOLLAMUSE_STORAGE_PROVIDER', 'cos')
    monkeypatch.setenv('HOLLAMUSE_COS_BUCKET', 'hollamuse-test')
    monkeypatch.delenv('HOLLAMUSE_STORAGE_ROOT', raising=False)
    assert sync_stage.local_hollamuse_sync()

    monkeypatch.setenv('HOLLAMUSE_COS_BUCKET', '')
    assert not sync_stage.local_hollamuse_sync()

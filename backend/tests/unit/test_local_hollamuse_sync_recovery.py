"""Tests for single-host Hollamuse local inline sync dead/stale job recovery."""

import sys
from unittest.mock import MagicMock

import pytest


@pytest.fixture
def sync_router_module():
    from tests.unit.test_sync_cloud_tasks import _load_sync_router_for_fast_path

    module, saved_modules, _, _, _, _ = _load_sync_router_for_fast_path()
    try:
        module._DEAD_LOCAL_LOCK_CLEARED.clear()
        module.get_durable_job_status = MagicMock(return_value=None)
        module.admit_sync_job_poll = MagicMock(return_value=True)
        module.get_sync_ledger_fence_mode = MagicMock(return_value=module.SyncLedgerFenceMode.LEGACY)
        yield module
    finally:
        sys.modules.pop('routers.sync', None)
        sys.modules.pop('utils.sync.pipeline', None)
        sys.modules.pop('utils.sync.ledger_completion', None)
        for mod_name, original in saved_modules.items():
            if original is None:
                sys.modules.pop(mod_name, None)
            else:
                sys.modules[mod_name] = original


def test_dead_local_fresh_processing_job_clears_lock_once_and_finalizes(sync_router_module):
    module = sync_router_module
    module._local_inline_backfill_enabled = MagicMock(return_value=True)
    dead_job = {
        'job_id': 'job-fresh-dead',
        'uid': 'test-uid',
        'status': 'processing',
        'lane': 'fresh',
        'dispatch_mode': 'inline',
        'created_stage': 'local',
        'started_at': module._LOCAL_WORKER_STARTED_AT - 120.0,
        'created_at': module._LOCAL_WORKER_STARTED_AT - 180.0,
        'content_id': 'content-1',
    }
    finalized_job = {**dead_job, 'status': 'failed', 'error': 'sync_worker_stale', 'reason_code': 'sync_worker_stale'}
    module.get_sync_job = MagicMock(return_value=dead_job)
    module.clear_job_run_lock = MagicMock()
    module.try_acquire_job_run_lock = MagicMock(return_value='recovery-lock')
    module.finalize_sync_job_failure_now = MagicMock(return_value=finalized_job)
    module.release_job_run_lock = MagicMock()

    response = module.get_sync_job_status('job-fresh-dead', uid='test-uid')

    assert response['status'] == 'failed'
    assert response['reason_code'] == 'sync_worker_stale'
    module.clear_job_run_lock.assert_called_once_with('job-fresh-dead')
    module.finalize_sync_job_failure_now.assert_called_once()
    assert module.finalize_sync_job_failure_now.call_args.kwargs['error_code'] == 'sync_worker_stale'
    module.release_job_run_lock.assert_called_once_with('job-fresh-dead', 'recovery-lock')

    # A second poll of the same dead job while still non-terminal must not clear the lock again.
    module.get_sync_job_status('job-fresh-dead', uid='test-uid')
    module.clear_job_run_lock.assert_called_once_with('job-fresh-dead')


def test_dead_local_backfill_queued_job_clears_lock_finalizes_and_releases_slot(sync_router_module):
    module = sync_router_module
    module._local_inline_backfill_enabled = MagicMock(return_value=True)
    dead_job = {
        'job_id': 'job-backfill-queued-dead',
        'uid': 'test-uid',
        'status': 'queued',
        'lane': 'backfill',
        'dispatch_mode': 'inline',
        'created_stage': 'local',
        'started_at': None,
        'created_at': module._LOCAL_WORKER_STARTED_AT - 300.0,
        'content_id': 'content-2',
    }
    finalized_job = {**dead_job, 'status': 'failed', 'error': 'sync_dispatch_lost', 'reason_code': 'sync_dispatch_lost'}
    module.get_sync_job = MagicMock(return_value=dead_job)
    module.clear_job_run_lock = MagicMock()
    module.try_acquire_job_run_lock = MagicMock(return_value='recovery-lock')
    module.finalize_sync_job_failure_now = MagicMock(return_value=finalized_job)
    module.release_backfill_slot = MagicMock()
    module.release_job_run_lock = MagicMock()
    module.sync_dead_letters.get_dead_letter = MagicMock(
        return_value={'job_id': 'job-backfill-queued-dead', 'uid': 'test-uid', 'status': 'pending'}
    )

    response = module.get_sync_job_status('job-backfill-queued-dead', uid='test-uid')

    assert response['status'] == 'failed'
    assert response['reason_code'] == 'sync_dispatch_lost'
    module.clear_job_run_lock.assert_called_once_with('job-backfill-queued-dead')
    module.finalize_sync_job_failure_now.assert_called_once()
    assert module.finalize_sync_job_failure_now.call_args.kwargs['error_code'] == 'sync_dispatch_lost'
    module.release_backfill_slot.assert_called_with('test-uid', 'job-backfill-queued-dead')
    module.release_job_run_lock.assert_called_once_with('job-backfill-queued-dead', 'recovery-lock')


def test_in_process_local_inline_job_with_held_lock_is_not_finalized(sync_router_module):
    module = sync_router_module
    module._local_inline_backfill_enabled = MagicMock(return_value=True)
    live_job = {
        'job_id': 'job-fresh-live',
        'uid': 'test-uid',
        'status': 'processing',
        'lane': 'fresh',
        'dispatch_mode': 'inline',
        'created_stage': 'local',
        'started_at': module._LOCAL_WORKER_STARTED_AT + 10.0,
        'created_at': module._LOCAL_WORKER_STARTED_AT + 5.0,
    }
    module.get_sync_job = MagicMock(return_value=live_job)
    module.is_sync_job_stale = MagicMock(return_value=True)
    module.clear_job_run_lock = MagicMock()
    module.try_acquire_job_run_lock = MagicMock(return_value=None)
    module.finalize_sync_job_failure_now = MagicMock()

    response = module.get_sync_job_status('job-fresh-live', uid='test-uid')

    assert response['status'] == 'processing'
    module.clear_job_run_lock.assert_not_called()
    module.try_acquire_job_run_lock.assert_called_once_with('job-fresh-live')
    module.finalize_sync_job_failure_now.assert_not_called()


def test_non_local_inline_job_is_never_finalized_by_polling(sync_router_module):
    module = sync_router_module
    module._local_inline_backfill_enabled = MagicMock(return_value=False)
    job = {
        'job_id': 'job-non-local',
        'uid': 'test-uid',
        'status': 'processing',
        'lane': 'fresh',
        'dispatch_mode': 'inline',
        'created_stage': 'local',
        'started_at': module._LOCAL_WORKER_STARTED_AT - 1200.0,
        'created_at': module._LOCAL_WORKER_STARTED_AT - 1200.0,
    }
    module.get_sync_job = MagicMock(return_value=job)
    module.is_sync_job_stale = MagicMock(return_value=True)
    module.clear_job_run_lock = MagicMock()
    module.try_acquire_job_run_lock = MagicMock(return_value='unexpected')
    module.finalize_sync_job_failure_now = MagicMock()

    response = module.get_sync_job_status('job-non-local', uid='test-uid')

    assert response['status'] == 'processing'
    module.clear_job_run_lock.assert_not_called()
    module.try_acquire_job_run_lock.assert_not_called()
    module.finalize_sync_job_failure_now.assert_not_called()

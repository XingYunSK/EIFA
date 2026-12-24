"""Qwen EMPTY_UNEXPECTED routes through confirmation retry and empty_success_guard."""

import threading
from unittest.mock import MagicMock

import pytest

from tests.unit.test_sync_capture_pipeline import pipeline  # noqa: F401
from utils.stt.outcomes import TranscriptionFailure, TranscriptionOutcome


@pytest.mark.parametrize('local_qwen', [False, True])
def test_qwen_double_empty_settles_as_silence_on_healthy_chain(pipeline, monkeypatch, tmp_path, local_qwen):  # noqa: F811
    module, _store = pipeline
    wav = tmp_path / '1700000000.wav'
    wav.write_bytes(b'RIFFfake')
    monkeypatch.setattr(module, 'get_prerecorded_service', lambda language: ('qwen', None, 'qwen3-asr-flash'))
    monkeypatch.setattr(module, '_uses_local_audio', lambda: local_qwen)

    calls = []

    def fail_empty(*args, **kwargs):
        calls.append(1)
        raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider='qwen')

    if local_qwen:
        import utils.stt.qwen as qwen_mod

        monkeypatch.setattr(
            qwen_mod, 'configuration', lambda: type('Cfg', (), {'short_model': 'qwen3-asr-flash'})()
        )
        monkeypatch.setattr(qwen_mod, 'byte_transcript', fail_empty)
        monkeypatch.setattr(module.empty_recovery, 'inspect_strict', lambda path: (b'\x00' * 32000, 1.0, []))
    else:
        monkeypatch.setattr(module, 'prerecorded', fail_empty)

    monkeypatch.setattr(
        module.empty_success_guard, 'settle', lambda *a, **kw: (False, 'speech_positive_healthy_chain')
    )
    silence = MagicMock()
    monkeypatch.setattr(module, '_record_empty_segment_as_silence', silence)

    errors = []
    result = module.process_segment(str(wav), 'uid-qwen', {}, threading.Lock(), errors)

    assert result is False
    assert errors == []
    if local_qwen:
        assert len(calls) == 1  # second pass inspects strict WAV and sees no spans
    else:
        assert len(calls) == 2
    silence.assert_called_once()


def test_qwen_double_empty_still_holds_when_guard_holds(pipeline, monkeypatch):  # noqa: F811
    module, _store = pipeline
    monkeypatch.setattr(module, 'get_prerecorded_service', lambda language: ('qwen', None, 'qwen3-asr-flash'))
    monkeypatch.setattr(module, '_uses_local_audio', lambda: False)

    calls = []

    def fail_empty(*args, **kwargs):
        calls.append(1)
        raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider='qwen')

    monkeypatch.setattr(module, 'prerecorded', fail_empty)
    monkeypatch.setattr(module.empty_success_guard, 'settle', lambda *a, **kw: (True, 'degraded_chain'))
    silence = MagicMock()
    monkeypatch.setattr(module, '_record_empty_segment_as_silence', silence)

    errors = []
    result = module.process_segment('1700000000.wav', 'uid-qwen', {}, threading.Lock(), errors)

    assert result is False
    assert errors == ['stt_empty_unexpected']
    assert len(calls) == 2
    silence.assert_not_called()


@pytest.mark.parametrize(
    'fun_asr,task_code,expected_outcome',
    [
        (False, 'SUCCESS_WITH_NO_VALID_FRAGMENT', TranscriptionOutcome.EMPTY_UNEXPECTED),
        (True, 'ASR_RESPONSE_HAVE_NO_WORDS', TranscriptionOutcome.EMPTY_UNEXPECTED),
        (False, 'INTERNAL_ERROR', TranscriptionOutcome.UPSTREAM_ERROR),
    ],
)
def test_qwen_file_transcript_classifies_empty_task_codes(monkeypatch, fun_asr, task_code, expected_outcome):
    import utils.stt.qwen as qwen_mod

    cfg = type(
        'Cfg',
        (),
        {
            'api_key': 'test-key',
            'file_model': 'qwen3-asr-flash-filetrans',
            'submit_url': 'https://example.com/submit',
            'tasks_url': 'https://example.com/tasks/',
            'request_timeout': 5.0,
            'file_timeout': 30.0,
            'poll_interval': 0.0,
        },
    )()
    monkeypatch.setattr(qwen_mod, 'configuration', lambda: cfg)

    class _FakeResp:
        def __init__(self, payload):
            self._payload = payload

        def raise_for_status(self):
            return None

        def json(self):
            return self._payload

    class _FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, *args, **kwargs):
            return _FakeResp({'output': {'task_id': 'task-1'}})

        def get(self, *args, **kwargs):
            return _FakeResp({'output': {'task_status': 'FAILED', 'code': task_code, 'message': task_code}})

    monkeypatch.setattr(qwen_mod.httpx, 'Client', _FakeClient)

    with pytest.raises(TranscriptionFailure) as exc_info:
        qwen_mod.file_transcript('https://api.example.com/audio.wav', fun_asr=fun_asr)
    assert exc_info.value.outcome == expected_outcome


def test_qwen_timestamped_bytes_uses_relative_temp_path(monkeypatch, tmp_path):
    import utils.other.storage as storage_mod
    import utils.stt.qwen as qwen_mod

    monkeypatch.chdir(tmp_path)
    cfg = type('Cfg', (), {'file_timeout': 30.0})()
    monkeypatch.setattr(qwen_mod, 'configuration', lambda: cfg)
    monkeypatch.setattr(qwen_mod, 'qwen_config', lambda: cfg)

    seen_signed = []
    seen_delete = []

    def fake_sign(path):
        seen_signed.append(path)
        return 'https://api.example.com/signed.wav'

    def fake_delete(path, delay_seconds):
        seen_delete.append((path, delay_seconds))

    monkeypatch.setattr(storage_mod, 'get_syncing_file_temporal_signed_url', fake_sign)
    monkeypatch.setattr(storage_mod, 'schedule_syncing_temporal_file_deletion', fake_delete)
    monkeypatch.setattr(qwen_mod, 'file_transcript', lambda url, **kwargs: ([{'text': 'ok'}], 'zh'))

    result = qwen_mod._timestamped_bytes(b'RIFFfake')
    assert result == ([{'text': 'ok'}], 'zh')
    assert len(seen_signed) == 1
    assert seen_signed[0].startswith('_temp/')
    assert not seen_signed[0].startswith('/')
    assert seen_delete == [(seen_signed[0], 90.0)]

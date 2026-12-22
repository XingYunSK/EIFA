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

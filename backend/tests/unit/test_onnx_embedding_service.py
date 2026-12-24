from __future__ import annotations

import io
import math
import sys
import wave
from pathlib import Path

import numpy as np
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'diarizer'))

import onnx_embedding_service as svc
from utils import speaker_permissions


def _make_pcm16_wav(duration_sec: float, sample_rate: int = 16000, freq_hz: float = 220.0) -> bytes:
    n = int(round(duration_sec * sample_rate))
    t = np.arange(n, dtype=np.float32) / float(sample_rate)
    samples = (0.35 * np.sin(2.0 * math.pi * freq_hz * t) * 32767.0).astype('<i2')
    buf = io.BytesIO()
    with wave.open(buf, 'wb') as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(samples.tobytes())
    return buf.getvalue()


def test_decode_audio_to_16k_mono_valid_and_short():
    wav_ok = _make_pcm16_wav(1.2)
    samples, dur = svc.decode_audio_to_16k_mono(wav_ok)
    assert samples.dtype == np.float32
    assert abs(dur - 1.2) < 0.01
    assert np.max(np.abs(samples)) <= 1.0

    wav_short = _make_pcm16_wav(0.2)
    samples_s, dur_s = svc.decode_audio_to_16k_mono(wav_short)
    assert abs(dur_s - 0.2) < 0.01
    assert len(samples_s) == 3200


def test_compute_fbank_80_shape_and_cmvn():
    wav = _make_pcm16_wav(1.0)
    samples, _ = svc.decode_audio_to_16k_mono(wav)
    feats = svc.compute_fbank_80(samples, sample_rate=16000)
    assert feats.dtype == np.float32
    assert feats.ndim == 3 and feats.shape[0] == 1 and feats.shape[2] == 80
    assert feats.shape[1] > 50
    assert np.max(np.abs(feats.mean(axis=1))) < 1e-4


def test_embedding_endpoints_health_unit_vec_and_errors(monkeypatch):
    class _FakeEmbedder:
        model_name = 'fake-wespeaker.onnx'
        dim = 4

        def embed_samples(self, samples, sample_rate=16000):
            assert sample_rate == 16000
            assert len(samples) >= 8000
            return [3.0, 4.0, 0.0, 0.0]

    monkeypatch.setattr(svc, '_embedder', _FakeEmbedder())
    client = TestClient(svc.app)

    r_health = client.get('/health')
    assert r_health.status_code == 200
    assert r_health.json() == {'status': 'healthy', 'model': 'fake-wespeaker.onnx', 'dim': 4}

    wav_ok = _make_pcm16_wav(1.0)
    for endpoint in ('/v2/embedding', '/v1/embedding'):
        r = client.post(endpoint, files={'file': ('clip.wav', wav_ok, 'audio/wav')})
        assert r.status_code == 200
        vec = np.asarray(r.json(), dtype=np.float32)
        assert vec.shape == (4,)
        assert abs(float(np.linalg.norm(vec)) - 1.0) < 1e-5
        assert np.allclose(vec, [0.6, 0.8, 0.0, 0.0], atol=1e-5)

    wav_short = _make_pcm16_wav(0.2)
    r_short = client.post('/v2/embedding', files={'file': ('short.wav', wav_short, 'audio/wav')})
    assert r_short.status_code == 422
    assert r_short.json()['detail']['error'] == 'audio_too_short'

    r_bad = client.post('/v2/embedding', files={'file': ('bad.wav', b'not-audio-at-all', 'audio/wav')})
    assert r_bad.status_code == 400


def test_named_speaker_prompts_allowed_respects_cn_release(monkeypatch):
    monkeypatch.setattr(speaker_permissions.users_db, 'get_user_valid_subscription', lambda _uid, provision=False: None)
    monkeypatch.delenv('HOLLAMUSE_CN_RELEASE', raising=False)
    assert speaker_permissions.named_speaker_prompts_allowed('u1') is False

    monkeypatch.setenv('HOLLAMUSE_CN_RELEASE', 'true')
    assert speaker_permissions.named_speaker_prompts_allowed('u1') is True

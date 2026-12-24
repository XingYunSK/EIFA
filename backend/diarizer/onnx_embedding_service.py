"""Lightweight CPU ONNX speaker-embedding service compatible with Omi's /v2/embedding contract.

Uses onnxruntime + kaldi-native-fbank (80-dim Fbank with utterance CMVN) and a
26 MB WeSpeaker VoxCeleb ResNet34-LM ONNX model — no PyTorch or pyannote needed.
"""

from __future__ import annotations

import asyncio
import io
import logging
import os
import subprocess
import wave
from contextlib import asynccontextmanager
from typing import Any, List, Optional, Tuple

import numpy as np
from fastapi import FastAPI, File, HTTPException, UploadFile

try:
    import kaldi_native_fbank as knf  # type: ignore[import-not-found]
except ImportError:  # pragma: no cover - local unit-test env may lack kaldi-native-fbank
    knf = None

try:
    import onnxruntime as ort  # type: ignore[import-untyped]
except ImportError:  # pragma: no cover
    ort = None

logger = logging.getLogger(__name__)

TARGET_SAMPLE_RATE = 16000
DEFAULT_MODEL_PATH = '/opt/speaker-embed/models/wespeaker_en_voxceleb_resnet34_LM.onnx'
MIN_EMBEDDING_AUDIO_DURATION = float(os.getenv('MIN_EMBEDDING_AUDIO_DURATION', '0.5'))
SPEAKER_EMBEDDING_THREADS = max(1, int(os.getenv('SPEAKER_EMBEDDING_THREADS', '2')))
SPEAKER_EMBEDDING_MAX_CONCURRENCY = max(1, int(os.getenv('SPEAKER_EMBEDDING_MAX_CONCURRENCY', '2')))


def _decode_with_ffmpeg(audio_bytes: bytes) -> Tuple[np.ndarray, float]:
    try:
        proc = subprocess.run(
            [
                'ffmpeg',
                '-nostdin',
                '-hide_banner',
                '-loglevel',
                'error',
                '-i',
                'pipe:0',
                '-ac',
                '1',
                '-ar',
                str(TARGET_SAMPLE_RATE),
                '-f',
                's16le',
                'pipe:1',
            ],
            input=audio_bytes,
            capture_output=True,
            check=True,
            timeout=30,
        )
    except Exception as error:
        raise ValueError(f'Failed to decode audio: {type(error).__name__}') from error
    if not proc.stdout or len(proc.stdout) < 2:
        raise ValueError('Decoded audio is empty')
    pcm = np.frombuffer(proc.stdout, dtype=np.int16)
    samples = pcm.astype(np.float32) / 32768.0
    return samples, len(samples) / float(TARGET_SAMPLE_RATE)


def decode_audio_to_16k_mono(audio_bytes: bytes) -> Tuple[np.ndarray, float]:
    """Decode audio bytes into float32 mono samples at 16 kHz in [-1.0, 1.0]."""
    if not audio_bytes:
        raise ValueError('Empty audio payload')
    try:
        with wave.open(io.BytesIO(audio_bytes), 'rb') as wf:
            channels = wf.getnchannels()
            sample_width = wf.getsampwidth()
            sample_rate = wf.getframerate()
            frames = wf.readframes(wf.getnframes())
        if channels == 1 and sample_width == 2 and sample_rate == TARGET_SAMPLE_RATE and frames:
            pcm = np.frombuffer(frames, dtype='<i2')
            samples = pcm.astype(np.float32) / 32768.0
            return samples, len(samples) / float(TARGET_SAMPLE_RATE)
    except (wave.Error, EOFError, ValueError):
        pass
    return _decode_with_ffmpeg(audio_bytes)


def _fallback_fbank_80(samples: np.ndarray, sample_rate: int) -> np.ndarray:
    """Pure-NumPy 80-bin log-mel Fbank fallback for environments without kaldi-native-fbank."""
    frame_len = int(round(0.025 * sample_rate))
    frame_step = int(round(0.010 * sample_rate))
    n_fft = 512
    n_mels = 80
    if len(samples) < frame_len:
        samples = np.pad(samples, (0, frame_len - len(samples)))
    num_frames = 1 + max(0, (len(samples) - frame_len) // frame_step)
    idx = np.arange(frame_len)[None, :] + (np.arange(num_frames) * frame_step)[:, None]
    frames = samples[idx]
    frames = frames - frames.mean(axis=1, keepdims=True)
    window = np.hanning(frame_len).astype(np.float32)
    mag = np.abs(np.fft.rfft(frames * window, n=n_fft)) ** 2

    def hz_to_mel(hz: np.ndarray) -> np.ndarray:
        return 2595.0 * np.log10(1.0 + hz / 700.0)

    def mel_to_hz(mel: np.ndarray) -> np.ndarray:
        return 700.0 * (10.0 ** (mel / 2595.0) - 1.0)

    low_mel = hz_to_mel(np.array([20.0], dtype=np.float32))[0]
    high_mel = hz_to_mel(np.array([sample_rate / 2.0], dtype=np.float32))[0]
    mel_points = np.linspace(low_mel, high_mel, n_mels + 2)
    hz_points = mel_to_hz(mel_points)
    bins = np.floor((n_fft + 1) * hz_points / sample_rate).astype(int)
    fb = np.zeros((n_mels, n_fft // 2 + 1), dtype=np.float32)
    for m in range(1, n_mels + 1):
        left, center, right = bins[m - 1], bins[m], bins[m + 1]
        if center > left:
            fb[m - 1, left:center] = (np.arange(left, center) - left) / float(center - left)
        if right > center:
            fb[m - 1, center:right] = (right - np.arange(center, right)) / float(right - center)
    mel_spec = np.maximum(mag @ fb.T, 1e-10)
    return np.log(mel_spec).astype(np.float32)


def compute_fbank_80(samples: np.ndarray, sample_rate: int = TARGET_SAMPLE_RATE) -> np.ndarray:
    """Compute utterance-CMVN 80-dim Kaldi Fbank with shape (1, T, 80) float32."""
    wav = np.asarray(samples, dtype=np.float32).reshape(-1)
    if knf is not None:
        opts = knf.FbankOptions()
        opts.frame_opts.dither = 0.0
        opts.frame_opts.snip_edges = True
        opts.frame_opts.samp_freq = float(sample_rate)
        opts.mel_opts.num_bins = 80
        fb = knf.OnlineFbank(opts)
        fb.accept_waveform(sample_rate, wav.tolist())
        fb.input_finished()
        num_frames = fb.num_frames_ready
        if num_frames <= 0:
            raise ValueError('No acoustic frames extracted from audio')
        mat = np.asarray([fb.get_frame(i) for i in range(num_frames)], dtype=np.float32)
    else:
        mat = _fallback_fbank_80(wav, sample_rate)
    if mat.ndim != 2 or mat.shape[0] <= 0 or mat.shape[1] != 80:
        raise ValueError(f'Unexpected Fbank shape: {mat.shape}')
    mat = mat - mat.mean(axis=0, keepdims=True)
    return mat[None, :, :]


class OnnxSpeakerEmbedder:
    """Thread-safe CPU ONNX Runtime wrapper for speaker embedding extraction."""

    def __init__(self, model_path: str, intra_op_threads: int = SPEAKER_EMBEDDING_THREADS):
        if ort is None:
            raise RuntimeError('onnxruntime is required for OnnxSpeakerEmbedder')
        if not os.path.exists(model_path):
            raise FileNotFoundError(f'Speaker embedding model not found: {model_path}')
        self.model_path = model_path
        self.model_name = os.path.basename(model_path)
        opts = ort.SessionOptions()
        opts.intra_op_num_threads = max(1, int(intra_op_threads))
        opts.inter_op_num_threads = 1
        opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        opts.log_severity_level = 3
        self._session = ort.InferenceSession(model_path, sess_options=opts, providers=['CPUExecutionProvider'])
        self._input_name = self._session.get_inputs()[0].name
        out_shape = self._session.get_outputs()[0].shape
        self.dim: Optional[int] = out_shape[-1] if out_shape and isinstance(out_shape[-1], int) else None

    def embed_samples(self, samples: np.ndarray, sample_rate: int = TARGET_SAMPLE_RATE) -> List[float]:
        feats = compute_fbank_80(samples, sample_rate=sample_rate)
        raw = self._session.run(None, {self._input_name: feats})[0]
        vec = np.asarray(raw, dtype=np.float32).reshape(-1)
        if vec.size == 0 or not np.isfinite(vec).all():
            raise ValueError('Embedding contains non-finite values')
        norm = float(np.linalg.norm(vec))
        if norm <= 0.0:
            raise ValueError('Embedding has zero norm')
        unit = vec / norm
        if self.dim is None:
            self.dim = int(unit.size)
        return unit.tolist()


_embedder: Optional[Any] = None
_semaphore: Optional[asyncio.Semaphore] = None


def _get_model_path() -> str:
    return os.getenv('SPEAKER_EMBEDDING_MODEL_PATH', DEFAULT_MODEL_PATH).strip() or DEFAULT_MODEL_PATH


def get_embedder() -> Any:
    global _embedder
    if _embedder is None:
        _embedder = OnnxSpeakerEmbedder(_get_model_path())
    return _embedder


def _get_semaphore() -> asyncio.Semaphore:
    global _semaphore
    if _semaphore is None:
        _semaphore = asyncio.Semaphore(SPEAKER_EMBEDDING_MAX_CONCURRENCY)
    return _semaphore


@asynccontextmanager
async def lifespan(_app: FastAPI):
    global _semaphore
    _semaphore = asyncio.Semaphore(SPEAKER_EMBEDDING_MAX_CONCURRENCY)
    model_path = _get_model_path()
    if os.path.exists(model_path):
        get_embedder()
        logger.info('ONNX speaker embedder loaded model=%s dim=%s', model_path, getattr(_embedder, 'dim', None))
    yield


app = FastAPI(title='Hollamuse ONNX Speaker Embedding', lifespan=lifespan)


@app.get('/health')
async def health_check() -> dict[str, Any]:
    emb = _embedder
    return {
        'status': 'healthy',
        'model': getattr(emb, 'model_name', os.path.basename(_get_model_path())),
        'dim': getattr(emb, 'dim', None),
    }


async def _handle_embedding(file: UploadFile) -> List[float]:
    audio_bytes = await file.read()
    try:
        samples, duration = await asyncio.to_thread(decode_audio_to_16k_mono, audio_bytes)
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error)) from error
    if duration < MIN_EMBEDDING_AUDIO_DURATION:
        raise HTTPException(
            status_code=422,
            detail={
                'error': 'audio_too_short',
                'min_duration': MIN_EMBEDDING_AUDIO_DURATION,
                'actual_duration': round(duration, 3),
            },
        )
    embedder = get_embedder()
    sem = _get_semaphore()
    async with sem:
        try:
            vec = await asyncio.to_thread(embedder.embed_samples, samples, TARGET_SAMPLE_RATE)
        except ValueError as error:
            raise HTTPException(status_code=422, detail=str(error)) from error
    arr = np.asarray(vec, dtype=np.float32).reshape(-1)
    if arr.size == 0 or not np.isfinite(arr).all():
        raise HTTPException(status_code=500, detail='Invalid embedding vector')
    norm = float(np.linalg.norm(arr))
    if norm <= 0.0:
        raise HTTPException(status_code=500, detail='Zero-norm embedding vector')
    return (arr / norm).tolist()


@app.post('/v2/embedding')
async def embedding_v2(file: UploadFile = File(...)) -> List[float]:
    return await _handle_embedding(file)


@app.post('/v1/embedding')
async def embedding_v1(file: UploadFile = File(...)) -> List[float]:
    return await _handle_embedding(file)

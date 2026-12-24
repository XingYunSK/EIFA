"""Qwen short-audio and asynchronous file adapters.

Protocol references: Alibaba Model Studio qwen-asr-api-reference. Short audio
has a recording-level span; file transcription preserves provider timestamps.
No speaker identity is inferred from a transcript or an audio channel.
"""

import base64
import ipaddress
import math
import logging
import os
import subprocess
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
from urllib.parse import quote, urlsplit

import httpx
from pydub import AudioSegment

from config.transcription_models import qwen_config
from config.prerecorded_stt import TranscriptionOutcome
from utils.stt.outcomes import TranscriptionFailure
from utils.speakers.display import DiarizationLabel

PROVIDER = 'qwen'
_EMPTY_TASK_CODES = frozenset({'SUCCESS_WITH_NO_VALID_FRAGMENT', 'ASR_RESPONSE_HAVE_NO_WORDS'})
logger = logging.getLogger(__name__)


def configuration():
    try:
        return qwen_config()
    except ValueError as error:
        raise TranscriptionFailure(TranscriptionOutcome.CONFIG_ERROR, provider=PROVIDER, retryable=False) from error


def language_hint(language):
    normalized = (language or '').lower().replace('_', '-').split('-')[0]
    return None if normalized in {'', 'multi', 'auto', 'und', 'unknown'} else normalized


def failure(error):
    logger.warning(
        'Qwen ASR failed exception_type=%s http_status=%s',
        type(error).__name__,
        error.response.status_code if isinstance(error, httpx.HTTPStatusError) else None,
    )
    if isinstance(error, httpx.TimeoutException):
        return TranscriptionFailure(TranscriptionOutcome.TIMEOUT, provider=PROVIDER)
    if isinstance(error, httpx.HTTPStatusError) and error.response.status_code in {401, 403}:
        return TranscriptionFailure(TranscriptionOutcome.CONFIG_ERROR, provider=PROVIDER, retryable=False)
    return TranscriptionFailure(TranscriptionOutcome.UPSTREAM_ERROR, provider=PROVIDER)


def response_json(response):
    response.raise_for_status()
    payload = response.json()
    if not isinstance(payload, dict) or payload.get('code'):
        raise ValueError('Qwen returned an invalid or failed response')
    return payload


def _public_url(value):
    parsed = urlsplit(value)
    if parsed.scheme not in {'https', 'http'} or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError('Qwen file transcription requires an accessible audio URL')
    if parsed.hostname in {'localhost', 'host.docker.internal'}:
        raise ValueError('Qwen cannot fetch local harness storage; configure publicly reachable audio storage')
    try:
        address = ipaddress.ip_address(parsed.hostname)
    except ValueError:
        return
    if not address.is_global:
        raise ValueError('Qwen cannot fetch private audio storage')


def enhance_audio_for_asr(source_path: str, output_dir: str = '_temp') -> str | None:
    """Apply lightweight far-field conditioning (90 Hz high-pass + dynamic norm).

    Writes a 16 kHz mono WAV under ``output_dir`` and returns its path, or
    returns ``None`` (fail-open) if ffmpeg is unavailable or fails.
    """
    if not source_path or not os.path.exists(source_path):
        return None
    out_path = os.path.join(output_dir, f'asr_enh_{uuid.uuid4().hex}.wav')
    try:
        os.makedirs(output_dir, exist_ok=True)
        subprocess.run(
            [
                'ffmpeg',
                '-nostdin',
                '-hide_banner',
                '-loglevel',
                'error',
                '-y',
                '-i',
                source_path,
                '-af',
                'highpass=f=90,dynaudnorm=f=150:g=15:p=0.9',
                '-ac',
                '1',
                '-ar',
                '16000',
                out_path,
            ],
            check=True,
            capture_output=True,
            timeout=60,
        )
        if os.path.exists(out_path) and os.path.getsize(out_path) > 44:
            return out_path
    except Exception as error:
        logger.warning('ASR audio enhancement skipped exception_type=%s', type(error).__name__)
    try:
        if os.path.exists(out_path):
            os.remove(out_path)
    except OSError:
        pass
    return None


def align_words_with_diarization(words: list[dict], speaker_turns: list[dict]) -> list[dict]:
    """Attach speaker labels from diarization turns onto Qwen3 timestamped words."""
    if not words or not speaker_turns:
        return words
    valid_turns = []
    for turn in speaker_turns:
        spk = turn.get('speaker')
        ts = turn.get('timestamp')
        if not spk or not isinstance(ts, (list, tuple)) or len(ts) != 2:
            continue
        valid_turns.append((float(ts[0]), float(ts[1]), spk))
    if not valid_turns:
        return words
    aligned: list[dict] = []
    for item in words:
        ts = item.get('timestamp')
        if not isinstance(ts, (list, tuple)) or len(ts) != 2:
            aligned.append(item)
            continue
        b, e = float(ts[0]), float(ts[1])
        best_spk = None
        best_overlap = 0.0
        for fb, fe, fspk in valid_turns:
            ov = min(e, fe) - max(b, fb)
            if ov > best_overlap:
                best_overlap = ov
                best_spk = fspk
        if best_spk is None:
            mid = 0.5 * (b + e)
            nearest_dist = float('inf')
            for fb, fe, fspk in valid_turns:
                dist = 0.0 if fb <= mid <= fe else min(abs(mid - fb), abs(mid - fe))
                if dist < nearest_dist:
                    nearest_dist = dist
                    best_spk = fspk
            if nearest_dist > 2.0:
                best_spk = item.get('speaker') or 'SPEAKER_00'
        aligned.append({**item, 'speaker': best_spk})
    return aligned


def file_transcript(
    audio_url,
    *,
    language=None,
    keywords=None,
    return_language=False,
    deadline=None,
    fun_asr=False,
    enable_itn=False,
    **kwargs,
):
    config = configuration()
    try:
        _public_url(audio_url)
    except ValueError as error:
        raise TranscriptionFailure(TranscriptionOutcome.CONFIG_ERROR, provider=PROVIDER, retryable=False) from error
    parameters = {'channel_id': [0], 'enable_itn': bool(enable_itn), 'enable_words': True}
    hint = language_hint(language)
    if fun_asr:
        # Single-channel Fun-ASR returns speaker IDs on sentences, not audio channels.
        parameters = {'channel_id': [0], 'diarization_enabled': True}
        if hint:
            parameters['language_hints'] = [hint, 'en'] if hint != 'en' else ['en', 'zh']
    elif hint:
        parameters['language'] = hint
    if keywords and not fun_asr:
        parameters['corpus'] = {'text': ', '.join(keywords)}
    deadline = (
        min(deadline, time.monotonic() + config.file_timeout)
        if deadline is not None
        else time.monotonic() + config.file_timeout
    )
    if deadline <= time.monotonic():
        raise TranscriptionFailure(TranscriptionOutcome.TIMEOUT, provider=PROVIDER)
    headers = {'Authorization': f'Bearer {config.api_key}'}
    try:
        with httpx.Client(timeout=min(config.request_timeout, max(0.1, deadline - time.monotonic()))) as client:
            submitted = response_json(
                client.post(
                    config.submit_url,
                    headers={**headers, 'X-DashScope-Async': 'enable'},
                    json={
                        'model': 'fun-asr' if fun_asr else config.file_model,
                        'input': {'file_urls': [audio_url]} if fun_asr else {'file_url': audio_url},
                        'parameters': parameters,
                    },
                )
            )
            task_id = submitted['output']['task_id']
            if not isinstance(task_id, str) or not task_id:
                raise ValueError('Missing Qwen task id')
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise httpx.ReadTimeout('Qwen transcription task deadline expired')
                task = response_json(
                    client.get(
                        config.tasks_url + quote(task_id, safe=''),
                        headers=headers,
                        timeout=min(config.request_timeout, remaining),
                    )
                )['output']
                status = task['task_status']
                if status == 'SUCCEEDED':
                    entry = task['results'][0] if fun_asr else task['result']
                    if not entry.get('transcription_url') and str(entry.get('code') or '').strip() in _EMPTY_TASK_CODES:
                        raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider=PROVIDER)
                    result_url = entry['transcription_url']
                    _public_url(result_url)
                    # Signed result URLs go to storage without the API credential.
                    result = response_json(
                        client.get(
                            result_url,
                            follow_redirects=True,
                            timeout=min(config.request_timeout, max(0.1, deadline - time.monotonic())),
                        )
                    )
                    break
                if status not in {'PENDING', 'RUNNING'}:
                    task_code = str(task.get('code') or '').strip()
                    subtask_codes = {
                        str(item.get('code') or '').strip()
                        for item in (task.get('results') or [])
                        if isinstance(item, dict) and item.get('code')
                    }
                    if task_code in _EMPTY_TASK_CODES or (subtask_codes and subtask_codes <= _EMPTY_TASK_CODES):
                        raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider=PROVIDER)
                    raise ValueError('Qwen transcription task did not succeed')
                time.sleep(min(config.poll_interval, max(0, deadline - time.monotonic())))
        words = []
        languages = set()
        tracks = result['transcripts']
        if not isinstance(tracks, list):
            raise ValueError('Invalid Qwen transcripts')
        for track in tracks:
            if track['channel_id'] != 0:
                raise ValueError('Unexpected Qwen audio channel')
            for sentence in track['sentences']:
                if sentence.get('language'):
                    languages.add(sentence['language'])
                # Word timestamps are optional for some languages. Sentence
                # timestamps are part of the filetrans response contract.
                speaker = None
                if fun_asr:
                    speaker = DiarizationLabel.from_asr_index(sentence.get('speaker_id')).raw_for_transport
                rows = [sentence] if fun_asr else sentence.get('words') or [sentence]
                for row in rows:
                    text = row['text']
                    start, end = row['begin_time'] / 1000.0, row['end_time'] / 1000.0
                    if (
                        not isinstance(text, str)
                        or not math.isfinite(start)
                        or not math.isfinite(end)
                        or start < 0
                        or end < start
                    ):
                        raise ValueError('Invalid Qwen timestamped text')
                    if text.strip():
                        words.append(
                            {'timestamp': [start, end], 'speaker': speaker, 'text': text + row.get('punctuation', '')}
                        )
        words.sort(key=lambda word: word['timestamp'][0])
        if not words:
            raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider=PROVIDER)
        detected = next(iter(languages)) if len(languages) == 1 else 'multi' if languages else hint or 'und'
        return (words, detected) if return_language else words
    except TranscriptionFailure:
        raise
    except (httpx.HTTPError, ValueError, KeyError, TypeError, IndexError) as error:
        raise failure(error) from error


def hybrid_file_transcript(
    audio_url,
    *,
    language=None,
    keywords=None,
    return_language=False,
    deadline=None,
):
    """Run Qwen3 file transcription and Fun-ASR diarization in parallel.

    Keeps Qwen3's superior text/ITN/corpus accuracy while projecting Fun-ASR's
    speaker turns onto Qwen3's timestamps. Gracefully degrades if one leg fails.
    """
    with ThreadPoolExecutor(max_workers=2) as pool:
        qwen_future = pool.submit(
            file_transcript,
            audio_url,
            language=language,
            keywords=keywords,
            return_language=True,
            deadline=deadline,
            fun_asr=False,
            enable_itn=True,
        )
        fun_future = pool.submit(
            file_transcript,
            audio_url,
            language=language,
            return_language=True,
            deadline=deadline,
            fun_asr=True,
        )

        qwen_result = None
        qwen_error: Exception | None = None
        try:
            qwen_result = qwen_future.result()
        except Exception as error:
            qwen_error = error

        fun_result = None
        fun_error: Exception | None = None
        try:
            fun_result = fun_future.result()
        except Exception as error:
            fun_error = error

    if qwen_result is not None:
        qwen_words, qwen_lang = qwen_result
        if fun_result is not None:
            fun_words, _ = fun_result
            words = align_words_with_diarization(qwen_words, fun_words)
        else:
            if fun_error is not None:
                logger.warning('Hybrid ASR diarization leg failed exception_type=%s', type(fun_error).__name__)
            words = qwen_words
        return (words, qwen_lang) if return_language else words

    if fun_result is not None:
        fun_words, fun_lang = fun_result
        if fun_words:
            if qwen_error is not None:
                logger.warning('Hybrid ASR Qwen3 leg failed; using Fun-ASR exception_type=%s', type(qwen_error).__name__)
            return (fun_words, fun_lang) if return_language else fun_words

    if isinstance(qwen_error, TranscriptionFailure):
        raise qwen_error
    if isinstance(fun_error, TranscriptionFailure):
        raise fun_error
    raise TranscriptionFailure(TranscriptionOutcome.UPSTREAM_ERROR, provider=PROVIDER)


def byte_transcript(
    audio_bytes,
    *,
    sample_rate=16000,
    channels=1,
    encoding=None,
    language=None,
    keywords=None,
    return_language=False,
    diarize=True,
    deadline=None,
    **kwargs,
):
    config = configuration()
    try:
        if encoding in {'pcm16', 'linear16', 'pcm_s16le'}:
            audio = AudioSegment.from_raw(
                BytesIO(audio_bytes), sample_width=2, frame_rate=sample_rate, channels=channels
            )
        else:
            audio = AudioSegment.from_file(BytesIO(audio_bytes))
        if len(audio) <= 0:
            raise ValueError('Empty audio')
        wav = BytesIO()
        audio.set_frame_rate(16000).set_channels(1).set_sample_width(2).export(wav, format='wav')
    except Exception as error:
        raise TranscriptionFailure(TranscriptionOutcome.INVALID_INPUT, provider=PROVIDER, retryable=False) from error
    duration = len(audio) / 1000.0
    encoded = base64.b64encode(wav.getvalue()).decode('ascii')
    if diarize or duration > config.short_max_seconds or len(encoded) > config.short_max_encoded_bytes:
        return _timestamped_bytes(
            wav.getvalue(), language=language, keywords=keywords, return_language=return_language, deadline=deadline
        )
    hint = language_hint(language)
    options = {'enable_itn': False}
    if hint:
        options['language'] = hint
    messages = []
    if keywords:
        messages.append({'role': 'system', 'content': ', '.join(keywords)})
    messages.append(
        {
            'role': 'user',
            'content': [
                {'type': 'input_audio', 'input_audio': {'data': 'data:audio/wav;base64,' + encoded}},
            ],
        }
    )
    try:
        timeout = (
            config.request_timeout if deadline is None else min(config.request_timeout, deadline - time.monotonic())
        )
        if timeout <= 0:
            raise httpx.ReadTimeout('Qwen transcription deadline expired')
        with httpx.Client(timeout=timeout) as client:
            payload = response_json(
                client.post(
                    config.chat_url,
                    headers={'Authorization': f'Bearer {config.api_key}'},
                    json={'model': config.short_model, 'messages': messages, 'stream': False, 'asr_options': options},
                )
            )
        text = payload['choices'][0]['message']['content']
        if not isinstance(text, str):
            raise ValueError('Invalid Qwen transcript')
        if not text.strip():
            raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider=PROVIDER)
        words = [{'timestamp': [0.0, duration], 'speaker': None, 'text': text.strip()}]
        return (words, hint or 'und') if return_language else words
    except TranscriptionFailure:
        raise
    except (httpx.HTTPError, ValueError, KeyError, IndexError, TypeError) as error:
        raise failure(error) from error


def _timestamped_bytes(wav_bytes, **kwargs):
    import tempfile
    from utils.other.storage import get_syncing_file_temporal_signed_url, schedule_syncing_temporal_file_deletion

    try:
        os.makedirs('_temp', exist_ok=True)
        with tempfile.NamedTemporaryFile(dir='_temp', suffix='.wav', prefix='qwen-asr-') as audio:
            audio.write(wav_bytes)
            audio.flush()
            rel_path = os.path.join('_temp', os.path.basename(audio.name))
            url = get_syncing_file_temporal_signed_url(rel_path)
            # Retain source audio for the bounded task lifetime, including a
            # timed-out task still fetching it. The existing janitor owns cleanup.
            schedule_syncing_temporal_file_deletion(rel_path, delay_seconds=qwen_config().file_timeout + 60)
            return file_transcript(url, **kwargs)
    except TranscriptionFailure:
        raise
    except Exception as error:
        raise TranscriptionFailure(TranscriptionOutcome.CONFIG_ERROR, provider=PROVIDER, retryable=False) from error

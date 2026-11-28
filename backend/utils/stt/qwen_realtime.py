"""Qwen's documented realtime ASR protocol behind the shared STTSocket."""

import asyncio
import audioop
import base64
import json
import math
import logging
import uuid
from urllib.parse import urlencode

import websockets

from utils.async_tasks import create_named_task
from utils.stt.socket import STTSocket
from utils.stt.qwen import configuration, language_hint
from utils.stt_cap_dispatch import live_provider

logger = logging.getLogger(__name__)


def event(kind, **fields):
    return json.dumps({'event_id': uuid.uuid4().hex, 'type': kind, **fields})


class QwenSocket(STTSocket):
    def __init__(self, ws, callback, sample_rate):
        self.ws, self.callback, self.sample_rate = ws, callback, sample_rate
        self.loop = asyncio.get_running_loop()
        self.queue = asyncio.Queue(maxsize=256)
        self.pending_byte = b''
        self.resample_state = None
        self.written_seconds = 0.0
        self.spans = {}
        self.closed = False
        self._death_reason = None
        self.done = asyncio.Event()
        self.drain_task = None
        self.sender = create_named_task(self._send(), name='qwen-asr-send')
        self.receiver = create_named_task(self._receive(), name='qwen-asr-receive')

    @property
    def is_connection_dead(self):
        return self._death_reason is not None

    @property
    def death_reason(self):
        return self._death_reason

    def send(self, data):
        if self.closed or self.is_connection_dead:
            return False
        if not data:
            return True
        try:
            if asyncio.get_running_loop() is not self.loop:
                self._death_reason = 'qwen_send_loop_mismatch'
                return False
            self.queue.put_nowait(data)
            return True
        except asyncio.QueueFull:
            self._death_reason = 'local_delivery_send_queue_full'
            return False
        except RuntimeError:
            self._death_reason = 'qwen_send_loop_mismatch'
            return False

    def finalize(self):
        # Server VAD owns utterance commits. Explicit commits are prohibited in
        # this mode. drain_and_close uses session.finish to flush the final tail.
        pass

    def finish(self):
        def schedule():
            if self.drain_task is None:
                self.drain_task = create_named_task(self._drain(), name='qwen-asr-drain')

        self.loop.call_soon_threadsafe(schedule)

    async def drain_and_close(self):
        if self.drain_task is None:
            self.drain_task = create_named_task(self._drain(), name='qwen-asr-drain')
        await asyncio.shield(self.drain_task)

    async def _drain(self):
        self.closed = True
        try:
            await asyncio.wait_for(self.queue.join(), timeout=30)
            if self.pending_byte:
                raise ValueError('Incomplete PCM sample at Qwen stream end')
            if self.is_connection_dead:
                raise RuntimeError('Qwen ASR transport failed')
            await self.ws.send(event('session.finish'))
            await asyncio.wait_for(self.done.wait(), timeout=60)
            if self.is_connection_dead:
                raise RuntimeError('Qwen ASR did not complete')
        finally:
            self.sender.cancel()
            self.receiver.cancel()
            await self.ws.close()
            await asyncio.gather(self.sender, self.receiver, return_exceptions=True)

    async def _send(self):
        try:
            while True:
                data = await self.queue.get()
                try:
                    aligned = self.pending_byte + data
                    self.pending_byte = aligned[-1:] if len(aligned) % 2 else b''
                    if self.pending_byte:
                        aligned = aligned[:-1]
                    if not aligned:
                        continue
                    if self.sample_rate != 16000:
                        aligned, self.resample_state = audioop.ratecv(
                            aligned,
                            2,
                            1,
                            self.sample_rate,
                            16000,
                            self.resample_state,
                        )
                    if aligned:
                        await self.ws.send(
                            event('input_audio_buffer.append', audio=base64.b64encode(aligned).decode('ascii'))
                        )
                        self.written_seconds += len(aligned) / 32000
                finally:
                    self.queue.task_done()
        except asyncio.CancelledError:
            raise
        except Exception as error:
            logger.warning('Qwen ASR send failed exception_type=%s', type(error).__name__)
            self._death_reason = 'connection_lost'
            self.done.set()

    async def _receive(self):
        try:
            async for raw in self.ws:
                message = json.loads(raw)
                kind = message['type']
                if kind == 'input_audio_buffer.speech_started':
                    self.spans[message['item_id']] = [message['audio_start_ms'] / 1000.0, None]
                elif kind == 'input_audio_buffer.speech_stopped':
                    self.spans[message['item_id']][1] = message['audio_end_ms'] / 1000.0
                elif kind == 'conversation.item.input_audio_transcription.completed':
                    text = message['transcript']
                    start, end = self.spans.pop(message['item_id'])
                    # session.finish may deliver the last utterance without a
                    # speech_stopped event; its upper bound is accepted PCM.
                    if end is None and self.closed:
                        end = self.written_seconds
                    if (
                        not isinstance(text, str)
                        or end is None
                        or not math.isfinite(start)
                        or not math.isfinite(end)
                        or start < 0
                        or end < start
                    ):
                        raise ValueError('Invalid Qwen utterance')
                    if text.strip():
                        self.callback(
                            [
                                {
                                    'start': start,
                                    'end': end,
                                    'text': text.strip(),
                                    'speaker': None,
                                    'is_user': False,
                                    'stt_provider': 'qwen',
                                }
                            ]
                        )
                elif kind in {'error', 'conversation.item.input_audio_transcription.failed'}:
                    raise ValueError('Qwen rejected realtime transcription')
                elif kind == 'session.finished':
                    self.done.set()
                    return
            if not self.done.is_set():
                raise RuntimeError('Qwen stream closed before session.finished')
        except asyncio.CancelledError:
            raise
        except Exception as error:
            logger.warning('Qwen ASR receive failed exception_type=%s', type(error).__name__)
            self._death_reason = 'connection_lost'
            self.done.set()


@live_provider('qwen', 1)
async def process_audio_qwen(callback, sample_rate, language=None, channels=1):
    config = configuration()
    if channels != 1 or not isinstance(sample_rate, int) or sample_rate <= 0:
        raise ValueError('Qwen realtime requires mono PCM with a positive sample rate')
    transcription = {}
    hint = language_hint(language)
    if hint:
        transcription['language'] = hint
    separator = '&' if '?' in config.realtime_url else '?'
    ws = await websockets.connect(
        config.realtime_url + separator + urlencode({'model': config.realtime_model}),
        extra_headers={'Authorization': f'Bearer {config.api_key}'},
        open_timeout=15,
        max_size=8 * 1024 * 1024,
    )
    try:
        await ws.send(
            event(
                'session.update',
                session={
                    'input_audio_format': 'pcm',
                    'sample_rate': 16000,
                    'input_audio_transcription': transcription,
                    'turn_detection': {'type': 'server_vad', 'threshold': 0.0, 'silence_duration_ms': 400},
                },
            )
        )
        async with asyncio.timeout(15):
            while True:
                message = json.loads(await ws.recv())
                if message['type'] == 'session.updated':
                    return QwenSocket(ws, callback, sample_rate)
                if message['type'] == 'error':
                    raise RuntimeError('Qwen rejected ASR session configuration')
    except BaseException:
        await ws.close()
        raise

"""One configuration entrypoint for Omi-managed cloud speech recognition.

Client-owned BYOK endpoints and offline decoders have their own contracts.
Credentials are environment-only; never share the chat gateway key implicitly.
"""

import os
from collections.abc import Mapping
from dataclasses import dataclass, field
from urllib.parse import urlsplit


@dataclass(frozen=True)
class QwenASRConfig:
    short_model: str = 'qwen3-asr-flash'
    realtime_model: str = 'qwen3-asr-flash-realtime'
    file_model: str = 'qwen3-asr-flash-filetrans'
    # The service origin supplied for this installation. All protocols have
    # explicit endpoints so another deployment can supply its documented URLs.
    origin: str = 'https://cn-beijing.maas.qianwenaiapi.com'
    request_timeout: float = 120.0
    file_timeout: float = 600.0
    poll_interval: float = 2.0
    short_max_seconds: float = 300.0
    short_max_encoded_bytes: int = 10_000_000
    api_key: str = field(default='', repr=False)
    chat_url: str = ''
    submit_url: str = ''
    tasks_url: str = ''
    realtime_url: str = ''


def qwen_enabled(env: Mapping[str, str] | None = None) -> bool:
    source = os.environ if env is None else env
    if source.get('OMI_ENV_STAGE') == 'offline' or source.get('PROVIDER_MODE') == 'offline':
        return False
    provider = source.get('OMI_STT_PROVIDER', 'qwen').strip()
    if provider not in {'qwen', 'legacy'}:
        raise ValueError('OMI_STT_PROVIDER must be qwen or legacy')
    return provider == 'qwen'


def qwen_config(*, require_key: bool = True, env: Mapping[str, str] | None = None) -> QwenASRConfig:
    source = os.environ if env is None else env
    defaults = QwenASRConfig()
    origin = source.get('QWEN_ASR_ORIGIN', defaults.origin).strip().rstrip('/')
    parsed = urlsplit(origin)
    if (
        parsed.scheme != 'https'
        or not parsed.hostname
        or parsed.username
        or parsed.password
        or parsed.query
        or parsed.fragment
        or parsed.path not in {'', '/'}
    ):
        raise ValueError('QWEN_ASR_ORIGIN must be an HTTPS origin without credentials, query or fragment')
    key = (source.get('QWEN_ASR_API_KEY') or source.get('DASHSCOPE_API_KEY') or '').strip()
    if require_key and not key:
        raise ValueError('Qwen transcription requires QWEN_ASR_API_KEY or DASHSCOPE_API_KEY')
    config = QwenASRConfig(
        origin=origin,
        api_key=key,
        chat_url=source.get('QWEN_ASR_CHAT_URL', origin + '/compatible-mode/v1/chat/completions'),
        submit_url=source.get('QWEN_ASR_SUBMIT_URL', origin + '/api/v1/services/audio/asr/transcription'),
        tasks_url=source.get('QWEN_ASR_TASKS_URL', origin + '/api/v1/tasks/').rstrip('/') + '/',
        realtime_url=source.get('QWEN_ASR_REALTIME_URL', 'wss://' + parsed.netloc + '/api-ws/v1/realtime'),
    )
    for value, scheme in (
        (config.chat_url, 'https'),
        (config.submit_url, 'https'),
        (config.tasks_url, 'https'),
        (config.realtime_url, 'wss'),
    ):
        endpoint = urlsplit(value)
        if (
            endpoint.scheme != scheme
            or not endpoint.hostname
            or endpoint.username
            or endpoint.password
            or endpoint.fragment
        ):
            raise ValueError('Qwen ASR endpoints must use HTTPS/WSS without embedded credentials or fragments')
    return config


def transcription_models() -> tuple[str, ...]:
    config = QwenASRConfig()
    return config.short_model, config.realtime_model, config.file_model

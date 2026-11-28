"""Explicit OpenAI-compatible bindings for local development only."""

import os
from dataclasses import dataclass, field
from urllib.parse import urlparse

from config.transcription_models import qwen_config, qwen_enabled


@dataclass(frozen=True)
class LocalBinding:
    host: str
    api_key: str = field(repr=False)
    model: str
    transcription_models: tuple[str, ...]

    @property
    def transcription_model(self) -> str:
        return self.transcription_models[0]


def get_local_binding() -> LocalBinding | None:
    if os.environ.get('OMI_ENV_STAGE') != 'local':
        return None
    host = os.environ.get('LLM_BINDING_HOST', '').strip().rstrip('/')
    key = os.environ.get('LLM_BINDING_API_KEY', '').strip()
    if not host and not key:
        return None
    model = os.environ.get('LLM_BINDING_MODEL', '').strip()
    transcription_models = (qwen_config(require_key=False).short_model,) if qwen_enabled() else tuple(
        candidate.strip()
        for candidate in os.environ.get('STT_BINDING_MODEL', '').split(',')
        if candidate.strip()
    )
    if not all((host, key, model)):
        raise RuntimeError('Local chat binding requires HOST, API_KEY and LLM_BINDING_MODEL')
    if not transcription_models:
        raise RuntimeError('Legacy local transcription requires STT_BINDING_MODEL')
    parsed = urlparse(host)
    if parsed.scheme != 'https' or not parsed.hostname or parsed.username or parsed.password:
        raise RuntimeError('LLM_BINDING_HOST must be an HTTPS API base URL without credentials')
    return LocalBinding(host, key, model, transcription_models)

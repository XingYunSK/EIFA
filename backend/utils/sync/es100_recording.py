"""Origin identity from the ES100 WAL filename contract."""

import os
import re
from typing import NamedTuple

FIELD = 'es100_recording_id'
START_FIELD = 'es100_recording_started_at'
_WAL = re.compile(r'audio_es100_([0-9a-f]{64})_opus_16000_1_fs320_[0-9]+\.wav')


class Recording(NamedTuple):
    id: str
    start: float


def from_wav_path(path: str, start: float) -> Recording | None:
    match = _WAL.fullmatch(os.path.basename(path))
    return Recording(match.group(1), start) if match else None


def from_row(row: dict) -> str | None:
    return (row.get('external_data') or {}).get(FIELD) if row.get('source') == 'es100' else None

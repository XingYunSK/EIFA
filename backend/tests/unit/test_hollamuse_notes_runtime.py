"""The single-host API must generate notes without a separate queue worker."""

from pathlib import Path

import yaml


def test_hollamuse_inline_notes_runtime(monkeypatch):
    from utils.llm.shaped_agent import route_for_uid
    from utils.sync import processing_hold

    compose = Path(__file__).resolve().parents[2] / 'deploy' / 'hollamuse.compose.yaml'
    environment = yaml.safe_load(compose.read_text())['services']['api']['environment']
    for name in ('OMI_SHAPED_AGENT_MODE', 'SYNC_PROCESSING_HOLD_ENABLED'):
        monkeypatch.setenv(name, environment[name])

    assert route_for_uid('local-test') == 'new'
    assert not processing_hold.enabled()

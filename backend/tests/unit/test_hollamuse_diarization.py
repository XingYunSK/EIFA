from unittest.mock import MagicMock

import pytest

from utils.stt import qwen
from utils.stt.pre_recorded import postprocess_words


def test_fun_asr_sentence_speakers_survive_sync(monkeypatch):
    monkeypatch.setenv('QWEN_ASR_API_KEY', 'test')
    client = MagicMock()
    monkeypatch.setattr(qwen.httpx, 'Client', lambda **kwargs: client)
    http = client.__enter__.return_value
    http.post.return_value.json.return_value = {'output': {'task_id': 'test'}}
    task = {'task_status': 'SUCCEEDED', 'results': [{'transcription_url': 'https://example.org/result'}]}
    turns = [
        {
            'speaker_id': i,
            'text': '测试',
            'begin_time': n * 2000,
            'end_time': n * 2000 + 1500,
            'words': [{'text': '测试'}],
        }
        for n, i in enumerate([0, 1, 0])
    ]
    http.get.return_value.json.side_effect = [
        {'output': task},
        {'transcripts': [{'channel_id': 0, 'sentences': turns}]},
    ] * 2
    url = 'https://example.org/audio'
    words, lang = qwen.file_transcript(url, fun_asr=True, language='zh', return_language=True)
    body = http.post.call_args.kwargs['json']
    assert body['input'] == {'file_urls': [url]}
    assert body['parameters']['diarization_enabled'] is True
    assert body['model'] == 'fun-asr'
    assert lang == 'zh'
    assert [s.speaker for s in postprocess_words(words, 0)] == ['SPEAKER_00', 'SPEAKER_01', 'SPEAKER_00']
    del turns[0]['speaker_id']
    with pytest.raises(qwen.TranscriptionFailure):
        qwen.file_transcript(url, fun_asr=True)

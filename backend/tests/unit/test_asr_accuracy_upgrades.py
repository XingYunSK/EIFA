from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest

from models.transcript_segment import TranscriptSegment
from utils.stt import llm_correction, qwen
from utils.stt.outcomes import TranscriptionFailure, TranscriptionOutcome


def test_align_words_with_diarization_overlap_and_nearest_fallback():
    words = [
        {'timestamp': [0.0, 2.0], 'speaker': None, 'text': '你好'},
        {'timestamp': [2.5, 4.0], 'speaker': None, 'text': '世界'},
        {'timestamp': [5.0, 5.5], 'speaker': None, 'text': '啊'},
        {'timestamp': [20.0, 21.0], 'speaker': None, 'text': '远端'},
    ]
    turns = [
        {'timestamp': [0.0, 2.2], 'speaker': 'SPEAKER_00', 'text': 'a'},
        {'timestamp': [2.3, 4.2], 'speaker': 'SPEAKER_01', 'text': 'b'},
    ]
    aligned = qwen.align_words_with_diarization(words, turns)
    assert [w['speaker'] for w in aligned] == ['SPEAKER_00', 'SPEAKER_01', 'SPEAKER_01', 'SPEAKER_00']
    assert qwen.align_words_with_diarization(words, []) == words


def test_file_transcript_passes_language_hints_and_enable_itn(monkeypatch):
    monkeypatch.setenv('QWEN_ASR_API_KEY', 'test')
    client = MagicMock()
    monkeypatch.setattr(qwen.httpx, 'Client', lambda **kwargs: client)
    http = client.__enter__.return_value
    http.post.return_value.json.return_value = {'output': {'task_id': 't1'}}
    http.get.return_value.json.side_effect = [
        {'output': {'task_status': 'SUCCEEDED', 'results': [{'transcription_url': 'https://example.org/r1'}]}},
        {'transcripts': [{'channel_id': 0, 'sentences': [{'speaker_id': 0, 'text': 'hi', 'begin_time': 0, 'end_time': 1000}]}]},
        {'output': {'task_status': 'SUCCEEDED', 'result': {'transcription_url': 'https://example.org/r2'}}},
        {'transcripts': [{'channel_id': 0, 'sentences': [{'text': '5%', 'begin_time': 0, 'end_time': 1000}]}]},
    ]

    qwen.file_transcript('https://example.org/a.wav', language='zh', fun_asr=True)
    fun_body = http.post.call_args_list[0].kwargs['json']
    assert fun_body['parameters']['language_hints'] == ['zh', 'en']
    assert fun_body['parameters']['diarization_enabled'] is True

    qwen.file_transcript(
        'https://example.org/a.wav',
        language='zh',
        keywords=['代投', '达人号'],
        fun_asr=False,
        enable_itn=True,
    )
    qwen_body = http.post.call_args_list[1].kwargs['json']
    assert qwen_body['parameters']['enable_itn'] is True
    assert qwen_body['parameters']['corpus'] == {'text': '代投, 达人号'}


def test_hybrid_file_transcript_alignment_and_fallbacks(monkeypatch):
    qwen_words = [
        {'timestamp': [0.0, 2.0], 'speaker': None, 'text': '代投'},
        {'timestamp': [2.5, 4.0], 'speaker': None, 'text': '双佣'},
    ]
    fun_turns = [
        {'timestamp': [0.0, 2.1], 'speaker': 'SPEAKER_00', 'text': '带头'},
        {'timestamp': [2.4, 4.2], 'speaker': 'SPEAKER_01', 'text': '双端'},
    ]

    # 1. Both succeed -> Qwen3 text with Fun-ASR speaker labels.
    def fake_both(url, *, fun_asr=False, enable_itn=False, keywords=None, **_kw):
        if fun_asr:
            return fun_turns, 'zh'
        assert enable_itn is True
        assert keywords == ['代投', '双佣']
        return qwen_words, 'zh'

    monkeypatch.setattr(qwen, 'file_transcript', fake_both)
    words, lang = qwen.hybrid_file_transcript(
        'https://example.org/a.wav', language='zh', keywords=['代投', '双佣'], return_language=True
    )
    assert lang == 'zh'
    assert [(w['text'], w['speaker']) for w in words] == [('代投', 'SPEAKER_00'), ('双佣', 'SPEAKER_01')]

    # 2. Fun-ASR fails -> still return Qwen3 words.
    def fake_fun_fail(url, *, fun_asr=False, **_kw):
        if fun_asr:
            raise TranscriptionFailure(TranscriptionOutcome.UPSTREAM_ERROR, provider='qwen')
        return qwen_words, 'zh'

    monkeypatch.setattr(qwen, 'file_transcript', fake_fun_fail)
    words, lang = qwen.hybrid_file_transcript('https://example.org/a.wav', return_language=True)
    assert [w['text'] for w in words] == ['代投', '双佣']

    # 3. Qwen3 fails -> fall back to Fun-ASR words.
    def fake_qwen_fail(url, *, fun_asr=False, **_kw):
        if not fun_asr:
            raise TranscriptionFailure(TranscriptionOutcome.TIMEOUT, provider='qwen')
        return fun_turns, 'zh'

    monkeypatch.setattr(qwen, 'file_transcript', fake_qwen_fail)
    words, lang = qwen.hybrid_file_transcript('https://example.org/a.wav', return_language=True)
    assert [w['speaker'] for w in words] == ['SPEAKER_00', 'SPEAKER_01']

    # 4. Both empty -> raise EMPTY_UNEXPECTED.
    def fake_both_empty(url, *, fun_asr=False, **_kw):
        raise TranscriptionFailure(TranscriptionOutcome.EMPTY_UNEXPECTED, provider='qwen')

    monkeypatch.setattr(qwen, 'file_transcript', fake_both_empty)
    with pytest.raises(TranscriptionFailure) as exc:
        qwen.hybrid_file_transcript('https://example.org/a.wav', return_language=True)
    assert exc.value.outcome == TranscriptionOutcome.EMPTY_UNEXPECTED


def test_correct_transcript_segments_fixes_homophones_and_guards_hallucinations(monkeypatch):
    segments = [
        TranscriptSegment(id='s0', text='带头打人号', speaker='SPEAKER_00', speaker_id=0, is_user=False, start=0.0, end=2.0),
        TranscriptSegment(id='s1', text='嗯分拣一下', speaker='SPEAKER_01', speaker_id=1, is_user=False, start=2.5, end=4.0),
        TranscriptSegment(id='s2', text='保持原样', speaker='SPEAKER_00', speaker_id=0, is_user=False, start=4.5, end=6.0),
    ]

    class _FakeLLM:
        def invoke(self, prompt):
            assert '代投' in prompt
            assert '混剪' in prompt
            return SimpleNamespace(
                content='```json\n{"0": "代投达人号", "1": "嗯混剪一下", "2": "这是一段被模型过度扩写且明显超出合理长度限制的幻觉内容用来验证拦截逻辑"}\n```'
            )

    monkeypatch.setattr(llm_correction, 'get_llm', lambda *a, **kw: _FakeLLM())
    fixed = llm_correction.correct_transcript_segments(segments, vocabulary=['代投', '混剪'], language='zh')
    assert len(fixed) == 3
    assert fixed[0].text == '代投达人号'
    assert fixed[0].id == 's0' and fixed[0].speaker == 'SPEAKER_00' and fixed[0].end == 2.0
    assert fixed[1].text == '嗯混剪一下'
    assert fixed[1].speaker_id == 1
    assert fixed[2].text == '保持原样'  # rejected runaway hallucination

    # Fail-open when LLM raises.
    class _BrokenLLM:
        def invoke(self, _prompt):
            raise RuntimeError('upstream down')

    monkeypatch.setattr(llm_correction, 'get_llm', lambda *a, **kw: _BrokenLLM())
    assert llm_correction.correct_transcript_segments(segments, vocabulary=['代投']) == segments


def test_transcription_preferences_schema_includes_llm_correction():
    from routers.users import TranscriptionPreferencesResponse, TranscriptionPreferencesUpdate

    resp = TranscriptionPreferencesResponse()
    assert resp.transcript_llm_correction is False
    upd = TranscriptionPreferencesUpdate(transcript_llm_correction=True)
    assert upd.transcript_llm_correction is True


def test_qwen3_file_transcript_prefers_sentence_text_over_cjk_words(monkeypatch):
    monkeypatch.setenv('QWEN_ASR_API_KEY', 'test')
    client = MagicMock()
    monkeypatch.setattr(qwen.httpx, 'Client', lambda **kwargs: client)
    http = client.__enter__.return_value
    http.post.return_value.json.return_value = {'output': {'task_id': 't-cjk'}}
    http.get.return_value.json.side_effect = [
        {'output': {'task_status': 'SUCCEEDED', 'result': {'transcription_url': 'https://example.org/r-cjk'}}},
        {
            'transcripts': [
                {
                    'channel_id': 0,
                    'sentences': [
                        {
                            'text': '需要显示具体的心率数字。',
                            'begin_time': 0,
                            'end_time': 2000,
                            'words': [
                                {'text': '需', 'begin_time': 0, 'end_time': 200},
                                {'text': '要', 'begin_time': 200, 'end_time': 400},
                            ],
                        }
                    ],
                }
            ]
        },
    ]

    words = qwen.file_transcript('https://example.org/a.wav', language='zh', fun_asr=False, enable_itn=True)
    assert [w['text'] for w in words] == ['需要显示具体的心率数字。']


def test_ensure_fun_asr_vocabulary_id_lifecycle_and_fail_open(monkeypatch):
    monkeypatch.setenv('QWEN_ASR_API_KEY', 'test')
    qwen._FUN_ASR_VOCAB_CACHE.clear()
    monkeypatch.setattr(qwen, '_redis_vocab_get', lambda _k: None)
    redis_writes = []
    monkeypatch.setattr(qwen, '_redis_vocab_set', lambda k, vid, h: redis_writes.append((k, vid, h)))

    client = MagicMock()
    monkeypatch.setattr(qwen.httpx, 'Client', lambda **kwargs: client)
    http = client.__enter__.return_value

    try:
        # Empty / legacy-only keywords make no HTTP calls.
        assert qwen.ensure_fun_asr_vocabulary_id([], cache_key='u1') is None
        assert qwen.ensure_fun_asr_vocabulary_id(['Omi', '  '], cache_key='u1') is None
        assert http.post.call_count == 0

        # Create once.
        http.post.return_value.json.return_value = {'output': {'vocabulary_id': 'vocab-1'}}
        vid1 = qwen.ensure_fun_asr_vocabulary_id(['代投', 'Hollamuse', 'Omi'], cache_key='user-1')
        assert vid1 == 'vocab-1'
        assert http.post.call_count == 1
        create_body = http.post.call_args_list[0].kwargs['json']
        assert create_body['model'] == 'speech-biasing'
        assert create_body['input']['action'] == 'create_vocabulary'
        assert create_body['input']['target_model'] == 'fun-asr'
        assert len(create_body['input']['prefix']) <= 10
        assert create_body['input']['prefix'].isalnum()
        assert create_body['input']['prefix'].islower()
        assert create_body['input']['vocabulary'] == [
            {'text': '代投', 'weight': 4, 'lang': 'zh'},
            {'text': 'Hollamuse', 'weight': 4, 'lang': 'en'},
        ]
        assert len(redis_writes) == 1

        # Cache hit skips HTTP.
        vid2 = qwen.ensure_fun_asr_vocabulary_id(['代投', 'Hollamuse'], cache_key='user-1')
        assert vid2 == 'vocab-1'
        assert http.post.call_count == 1

        # Changed terms trigger update_vocabulary.
        http.post.return_value.json.return_value = {'output': {}}
        vid3 = qwen.ensure_fun_asr_vocabulary_id(['代投', '混剪'], cache_key='user-1')
        assert vid3 == 'vocab-1'
        assert http.post.call_count == 2
        update_body = http.post.call_args_list[1].kwargs['json']
        assert update_body['input']['action'] == 'update_vocabulary'
        assert update_body['input']['vocabulary_id'] == 'vocab-1'

        # Fail-open on HTTP error for a new scope.
        http.post.side_effect = RuntimeError('boom')
        assert qwen.ensure_fun_asr_vocabulary_id(['新词'], cache_key='user-err') is None
    finally:
        qwen._FUN_ASR_VOCAB_CACHE.clear()


def test_fun_asr_multi_language_passes_default_hints_and_vocabulary_id(monkeypatch):
    monkeypatch.setenv('QWEN_ASR_API_KEY', 'test')
    monkeypatch.setattr(qwen, 'ensure_fun_asr_vocabulary_id', lambda kws, cache_key=None, deadline=None: 'vocab-hm')
    client = MagicMock()
    monkeypatch.setattr(qwen.httpx, 'Client', lambda **kwargs: client)
    http = client.__enter__.return_value
    http.post.return_value.json.return_value = {'output': {'task_id': 't-fun'}}
    http.get.return_value.json.side_effect = [
        {'output': {'task_status': 'SUCCEEDED', 'results': [{'transcription_url': 'https://example.org/r-fun'}]}},
        {'transcripts': [{'channel_id': 0, 'sentences': [{'speaker_id': 0, 'text': '代投Hollamuse', 'begin_time': 0, 'end_time': 1000}]}]},
    ]

    qwen.file_transcript(
        'https://example.org/a.wav',
        language='multi',
        keywords=['代投', 'Hollamuse'],
        fun_asr=True,
        vocabulary_scope='uid-1',
    )
    body = http.post.call_args.kwargs['json']
    assert body['parameters']['language_hints'] == ['zh', 'en']
    assert body['parameters']['vocabulary_id'] == 'vocab-hm'
    assert body['parameters']['diarization_enabled'] is True

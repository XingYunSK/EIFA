"""The saved depth changes the real daily-summary LLM request, not just settings UI."""

from unittest.mock import MagicMock

import pytest

from tests.unit.test_daily_summary_zero_coordinate_locations import _Convo, _configure, ext


@pytest.mark.parametrize(
    ('stored_depth', 'expected_text', 'excluded_text'),
    [
        ('brief', 'highlights: Max 4. One sentence each.', 'No fixed item count'),
        ('normal', 'Include up to 8 genuinely useful items per section', 'highlights: Max 4'),
        ('deep', 'Do not impose a fixed item count', 'highlights: Max 4'),
        ('not-a-depth', 'highlights: Max 4. One sentence each.', 'No fixed item count'),
    ],
)
def test_generation_uses_account_depth(ext, stored_depth, expected_text, excluded_text):
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'UTC', 'language': 'en', 'daily_summary_depth': stored_depth}
    )

    ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-09-30')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert expected_text in prompt
    assert excluded_text not in prompt
    assert 'Respond with ONLY valid JSON' in prompt
    if stored_depth == 'deep':
        assert 'A real decision with two to four sentences explaining the evidence and significance' in prompt
    if stored_depth == 'brief':
        assert 'Concrete follow-up action or blocker that still needs confirmation' in prompt
    if stored_depth != 'deep':
        ext.daily_summaries_db.get_daily_summaries.assert_not_called()
        ext.goals_db.get_user_goals.assert_not_called()


def test_deep_reflection_uses_only_earlier_recaps_and_active_goals(ext):
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'UTC', 'language': 'en', 'daily_summary_depth': 'deep'}
    )
    ext.daily_summaries_db.get_daily_summaries.return_value = [
        {'date': '2026-09-29', 'headline': 'Made progress', 'overview': 'Shipped the first prototype.'}
    ]
    ext.goals_db.get_user_goals.return_value = [
        {'title': 'Finish the project', 'description': 'Ship a working release'}
    ]

    ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-09-30')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert '2026-09-29: Made progress — Shipped the first prototype.' in prompt
    assert 'Finish the project: Ship a working release' in prompt
    ext.daily_summaries_db.get_daily_summaries.assert_called_once_with('user-1', limit=3, end_date='2026-09-29')
    ext.goals_db.get_user_goals.assert_called_once_with('user-1', limit=3)


def test_daily_recap_normalizes_a_sentinel_language_to_english(ext):
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'UTC', 'language': 'multi', 'daily_summary_depth': 'normal'}
    )

    ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-09-30')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert 'OUTPUT LANGUAGE: en.' in prompt
    assert 'OUTPUT LANGUAGE: multi.' not in prompt


def test_shared_kill_switch_restores_comprehensive_recap_language_prompt(ext, monkeypatch):
    _configure(ext)
    monkeypatch.setenv('EPISODE_OUTPUT_LANGUAGE_PIN', 'off')
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'UTC', 'language': 'ja', 'daily_summary_depth': 'normal'}
    )

    ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-09-30')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert 'You MUST write every word of this summary in ja' in prompt
    assert 'Keep names and quoted words verbatim.' not in prompt


def test_shared_kill_switch_restores_simple_recap_language_prompt(ext, monkeypatch):
    _configure(ext)
    monkeypatch.setenv('EPISODE_OUTPUT_LANGUAGE_PIN', 'off')
    ext.users_db.get_user_language_preference = MagicMock(return_value='ja')

    ext.get_conversation_summary('user-1', [_Convo('conversation-1')])

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert 'You MUST respond entirely in ja. Do NOT respond in English.' in prompt
    assert 'Write all output in ja.' not in prompt


def test_deep_reflection_missing_optional_context_still_generates(ext):
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'UTC', 'language': 'en', 'daily_summary_depth': 'deep'}
    )
    ext.daily_summaries_db.get_daily_summaries.side_effect = RuntimeError('unavailable')

    ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-09-30')

    assert 'Do not impose a fixed item count' in ext.get_llm.return_value.invoke.call_args.args[0]
    ext.record_fallback.assert_called_once()
    assert ext.record_fallback.call_args.kwargs['component'] == 'daily_summary'
    assert ext.record_fallback.call_args.kwargs['outcome'] == 'degraded'


def test_executive_brief_rules_and_chinese_auto_detect(ext):
    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'Asia/Shanghai', 'language': None, 'daily_summary_depth': 'brief'}
    )
    cn_convo = _Convo('conv-cn-1')
    cn_convo.structured = type(
        '_S',
        (),
        {'title': '漕河泾出海会与手环定价讨论', 'overview': '与合作方确认海外增长方案、499元内测价及下周推进计划。'},
    )()

    ext.generate_comprehensive_daily_summary('user-cn', [cn_convo], '2026-12-18')

    prompt = ext.get_llm.return_value.invoke.call_args.args[0]
    assert 'OUTPUT LANGUAGE: zh-CN.' in prompt
    assert 'Direct executive voice' in prompt
    assert 'Merge by event/theme' in prompt
    assert '忙碌的一天' in prompt
    assert 'unresolved_questions (actionable follow-up todos / open blockers ONLY)' in prompt
    assert 'knowledge_nuggets (今日观察 — recommended Wiki TOPICS ONLY)' in prompt
    assert 'Zero cross-section duplication' in prompt
    assert 'never pad' in prompt
    assert 'Must be a single integer' in prompt


def test_daily_summary_payload_coerces_conversation_numbers():
    from models.daily_summary_payload import DailySummaryPayload

    payload = DailySummaryPayload.model_validate(
        {
            'headline': '测试标题',
            'overview': '概览',
            'highlights': [
                {'topic': '主线', 'emoji': '📌', 'summary': '说明', 'conversation_numbers': 2},
                {'topic': '主线2', 'emoji': '📌', 'summary': '说明', 'conversation_numbers': ['3', '4', 'bad']},
            ],
            'unresolved_questions': [
                {'question': '跟进事项1', 'conversation_number': [1, 2]},
                {'question': '跟进事项2', 'conversation_number': '2'},
                {'question': '跟进事项3', 'conversation_number': 'n/a'},
            ],
            'decisions_made': [
                {'decision': '决策1', 'conversation_number': [3]},
            ],
            'knowledge_nuggets': [
                {'insight': '洞察1', 'conversation_number': [1, 2]},
                {'insight': '洞察2', 'conversation_number': None},
            ],
        }
    )

    assert payload.highlights[0].conversation_numbers == [2]
    assert payload.highlights[1].conversation_numbers == [3, 4]
    assert payload.unresolved_questions[0].conversation_number == 1
    assert payload.unresolved_questions[1].conversation_number == 2
    assert payload.unresolved_questions[2].conversation_number is None
    assert payload.decisions_made[0].conversation_number == 3
    assert payload.knowledge_nuggets[0].conversation_number == 1
    assert payload.knowledge_nuggets[1].conversation_number is None


def test_generate_daily_summary_handles_escaped_quotes_and_list_citation(ext):
    import json

    _configure(ext)
    ext.users_db.get_user_profile = MagicMock(
        return_value={'time_zone': 'Asia/Shanghai', 'language': 'zh-CN', 'daily_summary_depth': None}
    )
    raw = json.dumps(
        {
            'headline': '电商审核与投放复盘',
            'overview': '梳理夸大表述审核与批量测试策略。',
            'day_emoji': '📈',
            'highlights': [
                {
                    'topic': '审核问题',
                    'emoji': '⚠️',
                    'summary': '文案含"全屋制热，绝对无声"未过审。',
                    'conversation_numbers': [1],
                }
            ],
            'unresolved_questions': [{'question': '核实违规图片并替换文案。', 'conversation_number': [1]}],
            'decisions_made': [],
            'knowledge_nuggets': [
                {
                    'insight': '卖点文案应改为可验证指标，避免"绝对无声"等承诺。',
                    'conversation_number': [1, 2],
                }
            ],
        },
        ensure_ascii=False,
    )
    ext.get_llm.return_value.invoke.return_value = type('_Resp', (), {'content': raw})()

    result = ext.generate_comprehensive_daily_summary('user-1', [_Convo('conversation-1')], '2026-12-24')

    assert result['headline'] == '电商审核与投放复盘'
    assert result['highlights'][0]['summary'] == '文案含"全屋制热，绝对无声"未过审。'
    assert result['knowledge_nuggets'][0]['conversation_id'] == 'conversation-1'

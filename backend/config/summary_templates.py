"""First-party summary templates shipped by the Omi backend.

These records use the same App contract as user-created summary apps. Keeping the
definitions server-side means the client can present and execute the same resource
without embedding prompts or inventing template data locally.
"""

from typing import Any


_TEMPLATES: tuple[dict[str, Any], ...] = (
    {
        'id': 'omi-summary-meeting-notes',
        'name': '会议纪要',
        'description': '提炼讨论结论、关键依据、未决问题和后续行动。',
        'category': 'productivity-and-organization',
        'memory_prompt': '请按会议纪要输出：先写一句结论，再列出关键讨论、已确认决定、未决问题和行动项。行动项必须包含负责人（若能从对话确认）和时间要求（若能从对话确认），不要臆测。',
    },
    {
        'id': 'omi-summary-investor-conversation',
        'name': '投资人对谈',
        'description': '整理投资人关注点、产品价值、商业模式、异议和下一步融资材料。',
        'category': 'financial',
        'memory_prompt': '请按投资人对谈输出：投资人关注的问题、创业者的核心回答、得到认可的价值、存在的疑问或风险、融资与材料的下一步行动。只使用对话中有证据的内容，并为每条行动保留原话依据。',
    },
    {
        'id': 'omi-summary-user-interview',
        'name': '用户访谈',
        'description': '归纳用户需求、使用场景、痛点、原话和产品机会。',
        'category': 'communication-improvement',
        'memory_prompt': '请按用户访谈输出：用户背景与场景、当前做法、主要痛点、真实需求、代表性原话、产品机会和待验证问题。区分用户明确表达与推断，不要把推断写成事实。',
    },
    {
        'id': 'omi-summary-content-brief',
        'name': '内容选题',
        'description': '把对话整理成可执行的内容主题、观点、素材和发布动作。',
        'category': 'content-creation',
        'memory_prompt': '请按内容选题输出：主题、目标受众、核心观点、可引用原话、内容结构、标题方向和发布前行动项。保留对话中的具体事实，不虚构数据或案例。',
    },
    {
        'id': 'omi-summary-daily-review',
        'name': '每日复盘',
        'description': '回顾今天完成的事情、卡点、状态变化和明日计划。',
        'category': 'productivity-and-organization',
        'memory_prompt': '请按每日复盘输出：今天完成、重要进展、遇到的卡点、情绪或精力变化、得到的经验、明日最重要的三项行动。没有证据的内容留空。',
    },
)


def builtin_summary_template_records() -> list[dict[str, Any]]:
    """Return fresh App-shaped records so callers can safely enrich them."""
    return [
        {
            'id': template['id'],
            'name': template['name'],
            'uid': None,
            'private': False,
            'approved': True,
            'status': 'approved',
            'category': template['category'],
            'author': 'Omi',
            'description': template['description'],
            'image': '/assets/images/omi-app-icon.png',
            'capabilities': ['memories'],
            'memory_prompt': template['memory_prompt'],
            'enabled': True,
            'official': True,
            'is_popular': False,
            'disabled': False,
            'created_at': None,
        }
        for template in _TEMPLATES
    ]


def builtin_summary_template(app_id: str) -> dict[str, Any] | None:
    for record in builtin_summary_template_records():
        if record['id'] == app_id:
            return record
    return None

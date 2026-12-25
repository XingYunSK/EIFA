import 'package:flutter/material.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/app.dart';
import 'package:omi/widgets/extensions/string.dart';

/// High-level template categories for the Plaud-inspired template gallery.
enum SummaryTemplateGroup {
  general(
    labelZh: '通用',
    labelEn: 'General',
    icon: Icons.auto_awesome_outlined,
    color: Color(0xFF5B6CFA),
  ),
  meeting(
    labelZh: '会议',
    labelEn: 'Meetings',
    icon: Icons.groups_outlined,
    color: Color(0xFFD97706),
  ),
  business(
    labelZh: '商业',
    labelEn: 'Business',
    icon: Icons.handshake_outlined,
    color: Color(0xFF0F766E),
  ),
  interview(
    labelZh: '访谈',
    labelEn: 'Interviews',
    icon: Icons.forum_outlined,
    color: Color(0xFF7C3AED),
  ),
  learning(
    labelZh: '学习',
    labelEn: 'Learning',
    icon: Icons.menu_book_outlined,
    color: Color(0xFF2563EB),
  ),
  personal(
    labelZh: '个人',
    labelEn: 'Personal',
    icon: Icons.wb_sunny_outlined,
    color: Color(0xFFE11D48),
  ),
  social(
    labelZh: '社交分享',
    labelEn: 'Social',
    icon: Icons.card_giftcard_outlined,
    color: Color(0xFFEA580C),
  );

  const SummaryTemplateGroup({
    required this.labelZh,
    required this.labelEn,
    required this.icon,
    required this.color,
  });

  final String labelZh;
  final String labelEn;
  final IconData icon;
  final Color color;

  String label({required bool zh}) => zh ? labelZh : labelEn;
}

/// Visual metadata and output-structure preview for a summary template.
class SummaryTemplateMeta {
  const SummaryTemplateMeta({
    required this.group,
    required this.icon,
    required this.color,
    required this.popular,
    required this.longDescriptionZh,
    required this.longDescriptionEn,
    required this.previewMarkdownZh,
    required this.previewMarkdownEn,
  });

  final SummaryTemplateGroup group;
  final IconData icon;
  final Color color;
  final bool popular;
  final String longDescriptionZh;
  final String longDescriptionEn;
  final String previewMarkdownZh;
  final String previewMarkdownEn;

  String longDescription({required bool zh}) => zh ? longDescriptionZh : longDescriptionEn;
  String previewMarkdown({required bool zh}) => zh ? previewMarkdownZh : previewMarkdownEn;
}

const Map<String, SummaryTemplateMeta> _builtinMeta = {
  'omi-summary-comprehensive': SummaryTemplateMeta(
    group: SummaryTemplateGroup.general,
    icon: Icons.auto_awesome_rounded,
    color: Color(0xFF5B6CFA),
    popular: true,
    longDescriptionZh: '适合大多数长短录音。自动根据时长展开详尽度，输出元信息、核心结论、关键决策、带时间戳的分阶段讨论、未决风险与可勾选行动项。',
    longDescriptionEn: 'Best all-around summary. Scales depth with recording length, producing metadata, key decisions, timestamped sections, open risks, and checklist tasks.',
    previewMarkdownZh: '''> 日期时间：2026年12月23日 14:30  
> 时长：1小时36分 · 参与人：林晨、王悦

## 核心结论
用 2–3 句话交代背景、讨论主线与最终结果。

## 关键决策与共识
- **优先级确认**：先验证核心场景，再扩展渠道。

## 分阶段详尽内容
### [00:00:30–00:18:20] 议题背景与现状
- **现状数据**：保留原话中的关键数字、渠道表现与限制条件
  - 细化补充论据与不同意见

## 未决问题与风险
- 尚待核实的条件或分歧点

## 后续行动项
- [ ] 整理实验方案并同步群内 — 林晨 / 周五前''',
    previewMarkdownEn: '''> Date: Dec 23, 2026 14:30  
> Duration: 1h 36m

## Key Takeaways
2–3 sentences summarizing the context, core thread, and outcome.

## Decisions & Consensus
- **Priority**: Validate the core use case before scaling channels.

## Detailed Timeline
### [00:00:30–00:18:20] Context & Current State
- Key metrics, constraints, and viewpoints preserved in detail

## Action Items
- [ ] Share experiment plan — Owner / Friday''',
  ),
  'omi-summary-key-insights': SummaryTemplateMeta(
    group: SummaryTemplateGroup.general,
    icon: Icons.lightbulb_outline_rounded,
    color: Color(0xFF8B5CF6),
    popular: false,
    longDescriptionZh: '适合深度对谈、播客与脑暴复盘。帮你提炼反常识观点、可复用方法论以及原汁原味的金句引用。',
    longDescriptionEn: 'Surfaces contrarian insights, reusable frameworks, and quotable lines from deep discussions.',
    previewMarkdownZh: '''## 一句话核心洞察
点破整场对话最值得留存的底层判断。

## 关键见解
- **观点标题**：论证逻辑、适用边界与反例。

## 方法论与框架
1. 第一步：拆解问题边界
2. 第二步：用小样本验证假设

## 值得收藏的原话
> “把对话中的隐性知识留存下来，才是最核心的价值。” [00:12:40]

## 可延伸思考
- 下一步值得追问的 2–3 个问题''',
    previewMarkdownEn: '''## Core Insight
The single sharpest takeaway worth keeping.

## Key Insights
- **Claim**: Reasoning, boundaries, and counter-examples.

## Notable Quotes
> “Exact quote preserved from the transcript.” [00:12:40]''',
  ),
  'omi-summary-structured-outline': SummaryTemplateMeta(
    group: SummaryTemplateGroup.general,
    icon: Icons.account_tree_outlined,
    color: Color(0xFF0EA5E9),
    popular: false,
    longDescriptionZh: '按时间与话题切换建立严谨的层级大纲树，便于快速扫读、知识库归档与二次检索。',
    longDescriptionEn: 'Builds a clean hierarchical outline organized chronologically by topic shifts.',
    previewMarkdownZh: '''## 主题概览
1–2 句说明覆盖的议题范围。

## 层级大纲
### [00:00:00–00:15:10] 第一部分：核心主题
1. 子议题 A
   - 关键事实、数据与结论
2. 子议题 B
   - 正反观点与补充说明

## 关键术语与概念
- **术语**：对话中的具体含义''',
    previewMarkdownEn: '''## Topic Overview
Brief scope of the recording.

## Outline
### [00:00:00–00:15:10] Part 1: Main Topic
1. Subtopic A
   - Facts, metrics, and conclusions''',
  ),
  'omi-summary-panel-forum': SummaryTemplateMeta(
    group: SummaryTemplateGroup.meeting,
    icon: Icons.podcasts_rounded,
    color: Color(0xFF0284C7),
    popular: true,
    longDescriptionZh: '专为多嘉宾圆桌论坛、行业峰会、闭门沙龙与专题讲座打造。同时保留整场主线脉络，并按每位嘉宾单独拆解核心主张、案例与代表原话。',
    longDescriptionEn: 'Built for multi-guest roundtables, summits, and lectures. Captures the overall arc plus dedicated sections for each speaker, debates, and Q&A.',
    previewMarkdownZh: '''> 时间：2026年12月18日 · 时长：1小时34分  
> 主题：AI 出海、增长与产品化圆桌

## 活动概览与主线议题
用 3–5 句话概括整场活动的背景、核心命题、共识与主要分歧。

## 嘉宾观点分述
### 嘉宾 A · AI Agent 平台创始人
- **核心主张**：满意后付费，把价值和结果绑定。
- **实践案例**：贴近目标人群获取一线反馈完成冷启动。

### 嘉宾 B · 可穿戴硬件负责人
- **差异化思路**：硬件是入口，软件沉淀与持续体验才是壁垒。

## 观点碰撞与现场 Q&A
### [00:42:00–01:05:00] 增长渠道与商业化争论
- 记录不同嘉宾的互补/反驳观点与现场问答。

## 值得链接的嘉宾与后续动作
- [ ] 会后发送金句卡给各位嘉宾''',
    previewMarkdownEn: '''## Event Overview
Main theme, consensus, and key debates.

## Speaker Breakdown
### Speaker A
- **Core thesis**: Key argument, cases, and quotes.

## Debates & Q&A
- Clash of perspectives and audience questions.

## Follow-Up
- [ ] Share quote cards with panelists''',
  ),
  'omi-summary-meeting-notes': SummaryTemplateMeta(
    group: SummaryTemplateGroup.meeting,
    icon: Icons.groups_rounded,
    color: Color(0xFFD97706),
    popular: true,
    longDescriptionZh: '适合团队周会、项目沟通与跨部门对齐。输出会议结论、关键决策、带时间戳的分议题详尽讨论、未决风险与待办清单。',
    longDescriptionEn: 'Professional meeting minutes with conclusion, decisions, timestamped discussions, open risks, and checklist actions.',
    previewMarkdownZh: '''> 日期时间：2026年12月23日 14:44  
> 时长：1小时36分 · 平台：腾讯会议

## 会议结论
先用 1–2 句说明会议结果；如未最终拍板，明确标注当前状态。

## 关键决策与共识
- **决策项**：已确认方向与支撑依据。

## 分议题详尽讨论
### [00:00:30–00:24:15] 现有渠道与投放表现
- **现状**：记录账号状态、播放量、进群转化等具体数据
  - 保留不同发言人的补充说明与担忧

## 未决问题与风险
- 需要会后确认的数字、条款或跨团队依赖

## 行动项
- [ ] 输出合作方案草案 — 负责人 / 截止日期''',
    previewMarkdownEn: '''> Date: Dec 23, 2026 14:44  
> Duration: 1h 36m

## Summary Conclusion
Concise outcome statement, noting open approvals if any.

## Decisions
- **Decision**: Agreed direction with rationale.

## Detailed Discussion
### [00:00:30–00:24:15] Topic Name
- Detailed viewpoints, metrics, and trade-offs

## Action Items
- [ ] Draft follow-up proposal — Owner / Due date''',
  ),
  'omi-summary-project-report': SummaryTemplateMeta(
    group: SummaryTemplateGroup.meeting,
    icon: Icons.assessment_outlined,
    color: Color(0xFFEA580C),
    popular: true,
    longDescriptionZh: '参考正式团队复盘格式：按「主题 → 子主题 → 进展 / 问题与风险 / 下一步」展开，便于直接追踪责任与风险。',
    longDescriptionEn: 'Structured review report grouped by Topic → Subtopic → Progress, Risks, and Next Steps.',
    previewMarkdownZh: '''> 日期时间：2026年12月23日 14:30  
> 地点：807 会议室 · 参与人员：Peter、John

## 整体结论
概括整体进度与最关键的卡点。

## 1. 主题一
### 1.1 子主题一
- **进展**：里程碑更新、关键指标变化与已完成事项。
- **问题与风险**：阻塞点描述、潜在风险与所需资源。
- **下一步**：
  - [ ] 详细任务描述 — [负责人] 截止日期

## 需决策/支持事项
- 需要管理层或协作方拍板的问题''',
    previewMarkdownEn: '''> Date: Dec 23, 2026 14:30  
> Attendees: Peter, John

## 1. Topic 1
### 1.1 Subtopic 1
- **Progress**: Updates and completed milestones.
- **Issues & Risks**: Blockers and resources needed.
- **Next Steps**:
  - [ ] Detailed task — [Owner] Due date''',
  ),
  'omi-summary-brainstorm': SummaryTemplateMeta(
    group: SummaryTemplateGroup.meeting,
    icon: Icons.psychology_outlined,
    color: Color(0xFFF59E0B),
    popular: false,
    longDescriptionZh: '适合产品共创、营销脑暴与方案评审。梳理创意清单、方案优劣对比、被否决理由与最小验证步骤。',
    longDescriptionEn: 'Captures raw ideas, trade-off comparisons, rejected options, and MVP validation steps.',
    previewMarkdownZh: '''## 核心命题
本次要解决的问题与目标人群。

## 创意与方案清单
- **方向 A**：核心玩法与亮点

## 方案对比与取舍
- **优势 / 风险**：为什么优先做或暂缓

## 倾向方向与关键假设
- 必须最先验证的前提条件

## 下一步验证行动
- [ ] 设计最小可行实验方案''',
    previewMarkdownEn: '''## Core Problem
Problem statement and constraints.

## Ideas & Options
- **Option A**: Concept and upside

## Next Validation Steps
- [ ] Run MVP test''',
  ),
  'omi-summary-one-on-one': SummaryTemplateMeta(
    group: SummaryTemplateGroup.meeting,
    icon: Icons.people_outline_rounded,
    color: Color(0xFFB45309),
    popular: false,
    longDescriptionZh: '适合经理/成员、合伙人之间的 1 对 1 对齐，记录成果、阻塞点、双向反馈与各自承诺。',
    longDescriptionEn: 'Tailored for 1:1 check-ins covering wins, blockers, feedback, growth, and commitments.',
    previewMarkdownZh: '''## 沟通概览
1–2 句总结整体氛围与核心议题。

## 近况与成果对齐
- 近期推进重点与亮点成果

## 挑战、阻塞与反馈
- 遇到的阻力及协作调整建议

## 双方承诺与行动项
- [ ] 跟进事项 — 负责人''',
    previewMarkdownEn: '''## Overview
Brief summary of the 1:1.

## Progress & Blockers
- Key wins and friction points

## Commitments
- [ ] Follow-up action — Owner''',
  ),
  'omi-summary-business-collab': SummaryTemplateMeta(
    group: SummaryTemplateGroup.business,
    icon: Icons.handshake_rounded,
    color: Color(0xFF0F766E),
    popular: true,
    longDescriptionZh: '专为达人投放、渠道联运与商务谈判设计。重点保留渠道数据、合作模式、报价佣金、素材流程与待核实数字。',
    longDescriptionEn: 'Built for partnerships and creator deals: preserves channel metrics, pricing, commissions, deliverables, and next steps.',
    previewMarkdownZh: '''## 合作概览与结论
说明双方背景、意向温度与是否已敲定方案。

## 现有渠道与表现
- **平台表现**：粉丝/播放/转化数据与近期风险

## 合作模式与商业条款
- **合作方式**：产品置换、按视频或效果付费
- **报价与佣金**：保留数字与条件（不清晰处标“转录待核实”）

## 后续推进清单
- [ ] 拉群对接寄样与报价单''',
    previewMarkdownEn: '''## Partnership Overview
Context and alignment status.

## Commercial Terms
- **Model**: Barter, flat fee, or commission
- **Pricing**: Numbers noted as unverified if unclear

## Next Steps
- [ ] Share rate card and sample brief''',
  ),
  'omi-summary-sales-call': SummaryTemplateMeta(
    group: SummaryTemplateGroup.business,
    icon: Icons.trending_up_rounded,
    color: Color(0xFF059669),
    popular: false,
    longDescriptionZh: '适合客户拜访与销售跟进，提炼客户画像、痛点预算、决策链路、异议回应与推进动作。',
    longDescriptionEn: 'Organizes buyer context, pain points, budget/timeline, objections, and follow-up plan.',
    previewMarkdownZh: '''## 客户画像与拜访结论
客户背景、阶段与本次交流结果。

## 业务现状与核心痛点
- 现有做法及主要损失

## 异议与我方回应
- **客户顾虑**：回应要点与证据

## 跟进计划
- [ ] 发送方案与报价 — 负责人''',
    previewMarkdownEn: '''## Account Snapshot
Buyer context and deal stage.

## Objections & Responses
- Key concerns and how they were addressed

## Follow-Up Plan
- [ ] Send proposal and pricing''',
  ),
  'omi-summary-investor-conversation': SummaryTemplateMeta(
    group: SummaryTemplateGroup.business,
    icon: Icons.account_balance_outlined,
    color: Color(0xFF0D9488),
    popular: false,
    longDescriptionZh: '适合融资路演与投资人交流。配对梳理对方核心提问与回应、被认可价值、质疑风险及需补充的 BP/数据材料。',
    longDescriptionEn: 'Pairs investor questions with answers, highlights validated value, open doubts, and follow-up deck items.',
    previewMarkdownZh: '''## 对谈概览与信号
投资方关注方向与整体反馈温度。

## 投资人核心提问与回答
- **提问**：商业模式与壁垒如何验证？
  - **回答**：保留核心数据与推导逻辑

## 质疑、风险与待补强逻辑
- 需要进一步用数据回应的疑问

## 后续材料与推进动作
- [ ] 补充留存与毛利数据发给投资方''',
    previewMarkdownEn: '''## Meeting Signal
Investor focus and overall temperature.

## Q&A Breakdown
- **Question**: Core concern
  - **Answer**: Key evidence cited

## Follow-Up Materials
- [ ] Share updated deck and metrics''',
  ),
  'omi-summary-user-interview': SummaryTemplateMeta(
    group: SummaryTemplateGroup.interview,
    icon: Icons.record_voice_over_outlined,
    color: Color(0xFF7C3AED),
    popular: false,
    longDescriptionZh: '适合用户调研与需求访谈。严格区分用户明确表达与推断，保留痛点、替代方案、原话证据与产品机会。',
    longDescriptionEn: 'Research-grade summary separating explicit user statements from inference, with quotes and product opportunities.',
    previewMarkdownZh: '''## 受访者背景与使用场景
身份特征与触发需求的情境。

## 当前做法与核心痛点
- **明确表达**：用户描述的具体障碍与频次
- **分析推断**：潜在未说出口的诉求

## 代表性原话
> “每次返回 app 还要手动整理太麻烦了。”

## 产品机会与待验证假设
- 值得做原型验证的改进方向''',
    previewMarkdownEn: '''## Participant Context
Role, goal, and usage trigger.

## Pain Points & Verbatim Quotes
> “Exact quote expressing friction.”

## Opportunities to Validate
- Product hypotheses for follow-up''',
  ),
  'omi-summary-hiring-interview': SummaryTemplateMeta(
    group: SummaryTemplateGroup.interview,
    icon: Icons.badge_outlined,
    color: Color(0xFF9333EA),
    popular: false,
    longDescriptionZh: '适合招聘面试记录。基于客观对话证据汇总核心经历、能力亮点、潜在风险与薪资/到岗期待。',
    longDescriptionEn: 'Evidence-based candidate debrief covering experience, strengths, risks, and compensation/timing.',
    previewMarkdownZh: '''## 候选人概况与面试结论
应聘方向与整体匹配信号。

## 核心经历与能力证据
- **代表项目**：角色、动作与量化结果

## 亮点与存疑点
- 表现突出的证据 / 需下轮深挖的风险

## 后续流程
- [ ] 下轮重点核查问题''',
    previewMarkdownEn: '''## Candidate Overview
Background and initial fit signal.

## Strengths & Concerns
- Grounded evidence only

## Next Steps
- [ ] Areas to probe in next round''',
  ),
  'omi-summary-lecture-notes': SummaryTemplateMeta(
    group: SummaryTemplateGroup.learning,
    icon: Icons.menu_book_rounded,
    color: Color(0xFF2563EB),
    popular: false,
    longDescriptionZh: '适合演讲、课程与行业分享。按时间章节还原论证过程、案例数据、框架模型与精彩引语，方便复习。',
    longDescriptionEn: 'Turns lectures, talks, and workshops into structured study notes with frameworks and quotes.',
    previewMarkdownZh: '''## 核心主旨
讲者试图回答的核心问题与结论。

## 章节精要
### [00:00:00–00:22:10] 第一章：问题背景
- 论点解释、案例与数据推导

## 关键概念与框架
- **概念名称**：定义与应用场景

## 复习清单与可实践动作
- [ ] 可立刻尝试的方法或延伸阅读''',
    previewMarkdownEn: '''## Core Thesis
Main question and answer.

## Chapter Notes
### [00:00:00–00:22:10] Opening Framework
- Arguments, examples, and takeaways

## Review Checklist
- [ ] Concept to apply''',
  ),
  'omi-summary-content-brief': SummaryTemplateMeta(
    group: SummaryTemplateGroup.learning,
    icon: Icons.edit_note_rounded,
    color: Color(0xFF3B82F6),
    popular: false,
    longDescriptionZh: '把日常对话直接转化为自媒体选题 Brief，含受众定位、5 个标题方向、内容结构与可引用素材原话。',
    longDescriptionEn: 'Transforms conversations into content briefs with target audience, headline angles, outline, and quotes.',
    previewMarkdownZh: '''## 选题方向与目标受众
1–3 个最有传播潜力的角度与目标读者。

## 标题备选
1. 反常识/冲突型标题方向
2. 干货方法论标题方向

## 核心观点与内容结构
- 开头钩子 → 主体展开 → 结尾互动

## 制作与发布行动
- [ ] 整理案例素材并起草初稿''',
    previewMarkdownEn: '''## Topic & Audience
Strongest content angle and reader.

## Headline Ideas
1. Hook-driven headline option

## Production Checklist
- [ ] Draft script using cited quotes''',
  ),
  'omi-summary-daily-review': SummaryTemplateMeta(
    group: SummaryTemplateGroup.personal,
    icon: Icons.wb_sunny_outlined,
    color: Color(0xFFE11D48),
    popular: false,
    longDescriptionZh: '适合每天晚上的个人复盘，梳理今日完成、卡点消耗、情绪精力变化、收获以及明日三件要事。',
    longDescriptionEn: 'Evening reflection covering progress, friction, energy shifts, lessons, and tomorrow’s top 3.',
    previewMarkdownZh: '''## 今日概览
1–2 句概括今天的整体节奏与状态。

## 完成与重要进展
- 今天推进的关键事情

## 卡点与消耗
- 遇到的阻力或精力损耗点

## 明日最重要的三件事
- [ ] 第一件高优先级任务''',
    previewMarkdownEn: '''## Daily Snapshot
Pace and highlights of the day.

## Wins & Friction
- Progress made and what slowed things down

## Tomorrow’s Top 3
- [ ] Highest priority action''',
  ),
  'omi-summary-consultation': SummaryTemplateMeta(
    group: SummaryTemplateGroup.personal,
    icon: Icons.health_and_safety_outlined,
    color: Color(0xFFDB2777),
    popular: false,
    longDescriptionZh: '适合就医、法律、财务等专业咨询。克制忠实地记录评估依据、方案细节、剂量/注意事项与复查计划。',
    longDescriptionEn: 'Accurate, conservative notes for medical, legal, or financial consultations with dosages and follow-ups.',
    previewMarkdownZh: '''## 咨询概况
核心问题、背景与当前状态。

## 关键评估与解释
- 专业判断与风险提示（保留不确定措辞）

## 建议方案与细节
- 用药/处理步骤与频次（不清晰数值标“请核对医嘱/原文”）

## 复查与下一步行动
- [ ] 预约复查或补充材料''',
    previewMarkdownEn: '''## Consultation Context
Questions raised and background.

## Assessment & Recommendations
- Advice with uncertainty preserved and figures flagged if unclear

## Follow-Up
- [ ] Schedule follow-up check''',
  ),
  'omi-summary-guest-quote': SummaryTemplateMeta(
    group: SummaryTemplateGroup.social,
    icon: Icons.card_giftcard_rounded,
    color: Color(0xFFEA580C),
    popular: true,
    longDescriptionZh: '专为线下对谈与咖啡局打造。严格聚焦对面嘉宾的高光金句与核心洞见，自动过滤隐私敏感信息，生成可一键送给对方的《今日对谈金句卡》。',
    longDescriptionEn: 'Designed for coffee chats and 1:1 interviews. Highlights your guest’s sharpest quotes and insights with private details stripped, ready to share as a thoughtful gift card.',
    previewMarkdownZh: '''> 嘉宾：陈总  
> 身份：抖音电商操盘手  
> 主题：硬件入口与内容增长

## 核心金句
> 硬件本身不是终点，它是把线下高频对话变成持续服务的入口。

## 高光观点
- **先用低成本内容测试需求**：别急着铺大团队，先用轻量化测试验证真实付费意愿。
- **从策略指导走向直接给结果**：用户真正愿意买单的是省时间、立刻可用的结果。

## 对谈关键词
#硬件即入口 #内容增长 #高频刚需

## 后续互动建议
- [ ] 散会后发送金句卡给陈总''',
    previewMarkdownEn: '''> Guest: Alex  
> Role: E-commerce Operator  
> Topic: Hardware entry & growth

## Core Quote
> Hardware isn't the destination; it's the doorway that turns offline conversations into ongoing service.

## Key Insights
- **Validate with lightweight content**: Test real demand before scaling headcount.
- **Ship outcomes, not advice**: Users pay for immediate, tangible results.

## Keywords
#HardwareEntry #ContentGrowth #ProductStrategy''',
  ),
  'omi-summary-deal-consensus': SummaryTemplateMeta(
    group: SummaryTemplateGroup.social,
    icon: Icons.fact_check_outlined,
    color: Color(0xFF0D9488),
    popular: false,
    longDescriptionZh: '拜访完客户或合作方后 3 分钟发送。自动隐去内部底价与顾虑，仅保留双方确认的核心共识与下一步承诺，方便对方转发至公司内部群。',
    longDescriptionEn: 'Send 3 minutes after a client visit. Strips internal pricing and doubts, keeping only mutual consensus and agreed next steps.',
    previewMarkdownZh: '''> 合作方：渠道合作团队  
> 主题：首批试点合作方案

## 核心共识
- **试点周期**：先围绕单一高频场景完成 2 周小范围验证。
- **分工模式**：我方提供产品与总结能力，合作方引入真实门店反馈。

## 双方下一步
- [ ] 整理试点方案与排期 — 本周内
- [ ] 确认首批测试名单 — 下周一

## 关键词
#试点验证 #渠道合作 #共识对齐''',
    previewMarkdownEn: '''> Partner: Channel Team  
> Topic: Pilot Partnership Plan

## Core Consensus
- **Pilot scope**: Run a focused 2-week trial on one high-frequency workflow.

## Next Steps
- [ ] Share pilot schedule — this week''',
  ),
  'omi-summary-creator-post': SummaryTemplateMeta(
    group: SummaryTemplateGroup.social,
    icon: Icons.auto_stories_outlined,
    color: Color(0xFF9333EA),
    popular: false,
    longDescriptionZh: '专为创始人与创作者打造。优先提炼你自己随口说出的好观点，拆成封面钩子与 3–4 张图文滑卡，一键发小红书与朋友圈。',
    longDescriptionEn: 'Built for founders and creators. Turns your own sharpest spoken ideas into a cover hook and carousel slides ready for social posts.',
    previewMarkdownZh: '''> 封面标题：别再卖方法论了，用户只买结果  
> 主题：做 AI 工具产品的 3 个清醒判断

## 核心金句
> 聊的时候灵感爆棚，坐下来却写不出来，才是创作者最大的浪费。

## 分页观点
- **降低操作门槛**：小白用户不关心底层原理，打开就能用才是好产品。
- **高频场景先闭环**：与其服务所有人，不如先打透一个每天都发生的痛点。
- **把对话变成资产**：真正有壁垒的不是硬件，而是长期沉淀的个人上下文。

## 话题标签
#创业思考 #AI产品 #内容增长''',
    previewMarkdownEn: '''> Cover: Stop Selling Advice—Ship Outcomes  
> Topic: 3 Lessons Building AI Tools

## Core Quote
> The biggest waste for creators is having great ideas in conversation and losing them later.

## Slide Highlights
- **Lower friction**: Great tools feel effortless from the first tap.

## Tags
#FounderNotes #AIProducts #ContentGrowth''',
  ),
  'omi-summary-dinner-highlights': SummaryTemplateMeta(
    group: SummaryTemplateGroup.social,
    icon: Icons.celebration_outlined,
    color: Color(0xFFD97706),
    popular: false,
    longDescriptionZh: '把多人饭局、朋友聚会或闭门夜谈里的神金句、名场面与立下的 Flag 做成趣味卡片，甩进饭局群一发触达整桌人。',
    longDescriptionEn: 'Captures the best quotes, standout moments, and friendly pledges from group dinners, ready to drop in the group chat.',
    previewMarkdownZh: '''> 场景：创业者闭门夜谈

## 全场最佳金句
> 先把一件事做到让人忍不住发朋友圈，增长才刚开始。

## 饭局名场面
- **产品定位之争**：大家一致同意“工具要隐形，体验要惊喜”。
- **低粉爆款案例**：高频测试 + 垂类聚焦，小号也能跑出大结果。

## 饭局 Flag
- [ ] 下个月带新 Demo 再约一场复盘

## 关键词
#老友夜谈 #产品灵感 #年度Flag''',
    previewMarkdownEn: '''> Scene: Founder Dinner Chat

## Quote of the Night
> Growth begins the moment someone wants to share what you made without being asked.

## Highlights
- **Positioning debate**: Invisible tools, unforgettable moments.

## Pledges
- [ ] Meet again next month with a fresh demo''',
  ),
  'omi-summary-event-card': SummaryTemplateMeta(
    group: SummaryTemplateGroup.social,
    icon: Icons.view_carousel_outlined,
    color: Color(0xFFEA580C),
    popular: false,
    longDescriptionZh: '将圆桌论坛、沙龙或专题讲座拆成封面 + 每位嘉宾高光页，一键导出 4–6 张多图滑卡发行业群或朋友圈。',
    longDescriptionEn: 'Turns roundtables and lectures into a cover plus per-speaker highlight slides ready to share in group chats or socials.',
    previewMarkdownZh: '''> 封面标题：这场 AI 圆桌的 4 个清醒判断  
> 主题：出海、增长与硬件入口

## 核心金句
> 硬件本身不是终点，软件体验与持续上下文才是护城河。

## 嘉宾高光页
- **凯特琳 · 满意后付费**：AI 要为复杂任务交付可用结果，而不是只给快速回复。
- **硬件负责人 · 软件壁垒**：表带与外观决定佩戴意愿，APP 沉淀决定长期留存。

## 话题标签
#圆桌论坛 #AI出海 #行业洞察''',
    previewMarkdownEn: '''> Cover: 4 Takeaways from Tonight’s AI Panel  
> Topic: Global Growth & Hardware Entry

## Core Quote
> Software experience and ongoing context are the real moat.

## Guest Highlights
- **Panelist A · Outcome pricing**: Deliver usable results, not fast drafts.

## Tags
#Roundtable #AIGrowth #Insights''',
  ),
};

const String kGuestQuoteTemplateId = 'omi-summary-guest-quote';
const Set<String> kSocialShareTemplateIds = {
  'omi-summary-guest-quote',
  'omi-summary-deal-consensus',
  'omi-summary-creator-post',
  'omi-summary-dinner-highlights',
  'omi-summary-event-card',
};

bool isSocialShareTemplateId(String? appId) => appId != null && kSocialShareTemplateIds.contains(appId);

SummaryTemplateGroup _groupForCategory(String category) {
  final c = category.toLowerCase();
  if (c.contains('social') || c.contains('share')) {
    return SummaryTemplateGroup.social;
  }
  if (c.contains('sales') || c.contains('business') || c.contains('financial')) {
    return SummaryTemplateGroup.business;
  }
  if (c.contains('education') || c.contains('content')) {
    return SummaryTemplateGroup.learning;
  }
  if (c.contains('health') || c.contains('personal') || c.contains('life')) {
    return SummaryTemplateGroup.personal;
  }
  if (c.contains('communication')) {
    return SummaryTemplateGroup.interview;
  }
  return SummaryTemplateGroup.general;
}

/// Resolves group, icon, color, description, and preview Markdown for any [App] template.
SummaryTemplateMeta summaryTemplateMetaFor(App app) {
  final builtin = _builtinMeta[app.id];
  if (builtin != null) return builtin;
  final group = _groupForCategory(app.category);
  final desc = app.description.decodeString.trim();
  final prompt = (app.conversationPrompt ?? '').decodeString.trim();
  final fallbackPreview = prompt.isNotEmpty
      ? '## 生成指令预览\n\n$prompt'
      : '## 输出预览\n\n${desc.isNotEmpty ? desc : app.name.decodeString}';
  return SummaryTemplateMeta(
    group: group,
    icon: group.icon,
    color: group.color,
    popular: app.isPopular ?? false,
    longDescriptionZh: desc.isNotEmpty ? desc : '自定义 AI 总结模板。',
    longDescriptionEn: desc.isNotEmpty ? desc : 'Custom AI summary template.',
    previewMarkdownZh: fallbackPreview,
    previewMarkdownEn: fallbackPreview,
  );
}

const String _kFavoriteTemplateIdsKey = 'summary_template_favorite_ids';

Set<String> getFavoriteSummaryTemplateIds() {
  try {
    final raw = SharedPreferencesUtil().getStringList(_kFavoriteTemplateIdsKey);
    return raw.toSet();
  } catch (_) {
    return <String>{};
  }
}

Future<bool> toggleFavoriteSummaryTemplateId(String id) async {
  final current = getFavoriteSummaryTemplateIds();
  final added = current.add(id);
  if (!added) current.remove(id);
  try {
    await SharedPreferencesUtil().saveStringList(_kFavoriteTemplateIdsKey, current.toList());
  } catch (_) {}
  return added;
}

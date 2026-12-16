import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/chat/widgets/chat_entrance.dart';
import 'package:omi/pages/conversations/on_the_way_page.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/services/pending_work/pending_work_store.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

int countConversationsForLocalDay(Iterable<ServerConversation> conversations, DateTime day) {
  final localDay = day.toLocal();
  return conversations.where((conversation) {
    final at = (conversation.startedAt ?? conversation.createdAt).toLocal();
    return !conversation.discarded && at.year == localDay.year && at.month == localDay.month && at.day == localDay.day;
  }).length;
}

class ChatGreeting extends StatelessWidget {
  const ChatGreeting({
    super.key,
    required this.isConnected,
    this.name = '',
    this.hour,
    this.todayCount,
    this.standalone = false,
    this.onStarter,
    this.onOpenRecordings,
  });
  final bool isConnected;
  final String name;
  final int? hour;
  final int? todayCount;
  final bool standalone;

  /// Sends a starter question; the standalone tab shows them as a grid.
  final ValueChanged<String>? onStarter;
  final VoidCallback? onOpenRecordings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!isConnected) return Center(child: Text(l10n.noInternetConnection, textAlign: TextAlign.center));
    final h = hour ?? DateTime.now().hour;
    final greeting = h < 12
        ? l10n.greetingMorning
        : h < 18
            ? l10n.greetingAfternoon
            : l10n.greetingEvening;
    final heading = OmiType.title1.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.7, height: 1.2);
    final hello = name.trim().isEmpty ? greeting : l10n.greetingWithName(greeting, name.trim());
    if (standalone) {
      return _HmChatWelcome(
        hello: hello,
        onStarter: onStarter,
        onOpenRecordings: onOpenRecordings,
      );
    }
    final count = todayCount ??
        context.select<ConversationProvider?, int>(
          (provider) => countConversationsForLocalDay(provider?.conversations ?? const [], DateTime.now()),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 28, 18, OmiSpacing.md),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ChatRise(
              key: const Key('chat_greeting_rise'),
              child: Semantics(header: true, child: Text('$hello.', style: heading)),
            ),
            // "No conversations today." is a status line, not a greeting, and reads wrong early in
            // the day; the count line appears only once there is something to count.
            if (count > 0)
              ChatRise(
                key: const Key('chat_count_rise'),
                interval: ChatIntro.countLine,
                child: _ConversationCount(count: count, style: heading),
              ),
            const SizedBox(height: 10),
            ChatRise(
              key: const Key('chat_question_rise'),
              interval: ChatIntro.question,
              child: Text(
                l10n.whatDoYouWantToKnow,
                style: OmiType.title3.copyWith(
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.2,
                  height: 1.2,
                  color: OmiColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The Chat tab's empty state: pending-recordings banner, brand hero, welcome card with today's
/// date, and a 2×2 grid of recording questions that send on tap.
class _HmChatWelcome extends StatelessWidget {
  const _HmChatWelcome({required this.hello, this.onStarter, this.onOpenRecordings});

  final String hello;
  final ValueChanged<String>? onStarter;
  final VoidCallback? onOpenRecordings;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return ListView(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, OmiSpacing.md),
      children: [
        if (onOpenRecordings case final VoidCallback open) _PendingBanner(onOpen: open),
        const SizedBox(height: OmiSpacing.md),
        Center(
          child: Container(
            width: 112,
            height: 112,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: HmColors.isDark ? HmColors.card : Colors.white.withValues(alpha: .75),
              border: Border.all(color: HmColors.isDark ? HmColors.cardBorder : Colors.white, width: 3),
              boxShadow: HmColors.cardShadowForTheme,
            ),
            child: Image.asset('assets/images/hollamuse-logo.png', fit: BoxFit.contain),
          ),
        ),
        const SizedBox(height: OmiSpacing.md),
        HmCard(
          padding: const EdgeInsets.all(OmiSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(header: true, child: Text(hello, style: HmType.pageTitle)),
                      ],
                    ),
                  ),
                  _DateBadge(date: now),
                ],
              ),
              const SizedBox(height: OmiSpacing.md),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth < 280 || MediaQuery.textScalerOf(context).scale(16) > 22 ? 1 : 2;
                  const gap = OmiSpacing.sm;
                  final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final (icon, color, title, prompt) in [
                        (
                          Icons.today_rounded,
                          HmColors.primary,
                          context.l10n.today,
                          context.l10n.chatStarterPrompt('activity')
                        ),
                        (
                          Icons.checklist_rounded,
                          HmColors.success,
                          context.l10n.actionItems,
                          context.l10n.chatStarterPrompt('goal')
                        ),
                        (
                          Icons.manage_search_rounded,
                          HmColors.warning,
                          context.l10n.searchConversations,
                          context.l10n.chatStarterPrompt('capabilities')
                        ),
                        (
                          Icons.groups_rounded,
                          HmColors.oxygen,
                          context.l10n.recordings,
                          context.l10n.chatStarterPrompt('improve')
                        ),
                      ])
                        SizedBox(
                          width: width,
                          child: _StarterButton(
                            icon: icon,
                            color: color,
                            title: title,
                            onTap: onStarter == null ? null : () => onStarter!(prompt),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DateBadge extends StatelessWidget {
  const _DateBadge({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) => Semantics(
        label: MaterialLocalizations.of(context).formatMediumDate(date),
        excludeSemantics: true,
        child: Container(
          width: 54,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: HmColors.card,
            borderRadius: OmiRadius.mdAll,
            boxShadow: HmColors.cardShadowForTheme,
          ),
          child: Column(
            children: [
              Container(
                width: double.infinity,
                color: HmColors.primaryFill,
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('${date.month}',
                    textAlign: TextAlign.center,
                    style: HmType.caption.copyWith(fontWeight: FontWeight.w600, color: HmColors.primaryInk)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(date.day.toString().padLeft(2, '0'), style: HmType.section.copyWith(color: HmColors.text)),
              ),
            ],
          ),
        ),
      );
}

class _StarterButton extends StatelessWidget {
  const _StarterButton({required this.icon, required this.color, required this.title, this.onTap});

  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final badgeInk =
        ThemeData.estimateBrightnessForColor(color) == Brightness.light ? HmColors.primaryInk : Colors.white;
    return Semantics(
      button: true,
      child: Material(
        color: HmColors.page,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  OmiHaptics.selection();
                  onTap!();
                },
          borderRadius: const BorderRadius.all(Radius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.all(Radius.circular(8))),
                    child: Icon(icon, size: 17, color: badgeInk),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(title, style: HmType.body.copyWith(fontWeight: FontWeight.w500))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "N recordings to sync →" across the top of the Chat tab; hidden when nothing is pending.
class _PendingBanner extends StatelessWidget {
  const _PendingBanner({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => HomePendingRecordings(
        store: PendingWorkStore.instance,
        builder: (count) => HmCard(
          onTap: onOpen,
          margin: EdgeInsets.zero,
          semanticLabel: context.l10n.recordingsToSync,
          child: Row(
            children: [
              HmIconBadge(icon: Icons.cloud_sync_rounded, color: HmColors.primary, size: 44),
              const SizedBox(width: OmiSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.l10n.recordingsToSync, style: HmType.cardTitle),
                    const SizedBox(height: 2),
                    Text(context.l10n.syncCardReadyCount(count), style: HmType.secondary),
                  ],
                ),
              ),
              Container(
                width: 30,
                height: 30,
                decoration: const BoxDecoration(color: HmColors.primaryFill, shape: BoxShape.circle),
                child: const Icon(Icons.arrow_forward_rounded, size: 18, color: HmColors.primaryInk),
              ),
            ],
          ),
        ),
      );
}

class _ConversationCount extends StatelessWidget {
  const _ConversationCount({required this.count, required this.style});
  final int count;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final animation = ChatEntrance.animationOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Widget label(double progress) => Text(
          l10n.conversationsTodayCount((count * progress).round()),
          key: const Key('chat_today_count'),
          style: style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        );
    return Semantics(
      label: l10n.conversationsTodayCount(count),
      excludeSemantics: true,
      child: animation == null || reduceMotion
          ? label(1)
          : AnimatedBuilder(
              animation: animation,
              builder: (context, _) => label(ChatIntro.countProgress(animation.value)),
            ),
    );
  }
}

/// Selecting a question fills the draft. Sending remains an explicit action.
class ChatSuggestions extends StatelessWidget {
  const ChatSuggestions({
    super.key,
    required this.hasExistingData,
    required this.isConnected,
    required this.onSelected,
  });
  final bool hasExistingData;
  final bool isConnected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    if (!isConnected) return const SizedBox.shrink();
    final l10n = context.l10n;
    final prompts = hasExistingData
        ? {'decide': l10n.askSuggestDecide, 'owe': l10n.askSuggestOwe, 'notice': l10n.askSuggestNotice}
        : {'capabilities': l10n.chatStarterPrompt('capabilities'), 'goal': l10n.chatStarterPrompt('goal')};
    return LayoutBuilder(
      builder: (context, constraints) => ChatRise(
        interval: ChatIntro.suggestions,
        fadeOnly: true,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.xs),
          child: Row(
            children: [
              for (final prompt in prompts.entries)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                  child: OutlinedButton(
                    key: ValueKey('chat_starter_${prompt.key}'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OmiColors.textPrimary,
                      minimumSize: const Size(44, 44),
                      maximumSize: Size(constraints.maxWidth - OmiSpacing.md * 2, double.infinity),
                      side: BorderSide(color: OmiColors.border),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () => onSelected(prompt.value),
                    child: Text(prompt.value, style: OmiType.callout),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

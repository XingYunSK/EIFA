import 'package:flutter/material.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/folder.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_meta.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/recording_meeting_type.dart';
import 'package:omi/pages/conversation_detail/share.dart';
import 'package:omi/pages/conversation_detail/widgets.dart';
import 'package:omi/pages/conversation_detail/widgets/calendar_event_sheets.dart';
import 'package:omi/pages/conversation_detail/widgets/capture_recordings.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_detail_chip.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_entity_chips.dart';
import 'package:omi/pages/conversations/conversation_action_analytics.dart';
import 'package:omi/pages/conversations/widgets/move_to_folder_sheet.dart';
import 'package:omi/providers/folder_provider.dart';
import 'package:omi/utils/conversations/capture_groups.dart';
import 'package:omi/utils/conversations/conversation_title.dart';
import 'package:omi/utils/folders/folder_icon_mapper.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/platform/platform_manager.dart';

/// The conversation page's header (v3), shared by both tabs so switching between Summary and
/// Transcript never loses the title or the facts.
///
/// The title in large type (tap to rename), then one row of outlined chips: when it started and how
/// long it ran, and — when they apply — its folder, who spoke and the event's recordings. Visibility
/// lives in the ⋯ menu ([ConversationVisibilitySheet]).
class ConversationDetailHeader extends StatelessWidget {
  const ConversationDetailHeader({
    super.key,
    required this.onOpenRecordings,
    this.actions,
    this.es100Chapters = const [],
    this.onOpenEs100Chapters,
    this.onSelectEs100Chapter,
  });

  /// Opens the recordings sheet for an event several devices recorded.
  final void Function(List<CaptureRecording> recordings) onOpenRecordings;
  final Widget? actions;
  final List<ServerConversation> es100Chapters;
  final VoidCallback? onOpenEs100Chapters;
  final ValueChanged<ServerConversation>? onSelectEs100Chapter;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ConversationDetailProvider>();
    final conversation = provider.conversationOrNull;
    if (conversation == null) return const SizedBox.shrink();
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final meeting =
        ios && !conversation.isLocked ? recordingMeetingType(context, conversation.structured.meetingType) : null;
    final recordings = CaptureGroupPresentation.recordings(conversation);
    return Padding(
      padding: EdgeInsets.fromLTRB(OmiSpacing.md, ios ? OmiSpacing.sm : OmiSpacing.xxs, OmiSpacing.md, OmiSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (meeting != null)
            Padding(
              padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
              child: Text(meeting, style: HmType.secondary.copyWith(fontWeight: FontWeight.w600)),
            ),
          if (ios && actions != null)
            Row(
              children: [
                Expanded(child: _titleRow(context, provider, conversation)),
                const SizedBox(width: OmiSpacing.xs),
                actions!,
              ],
            )
          else
            _titleRow(context, provider, conversation),
          SizedBox(height: ios ? OmiSpacing.xxs : 14),
          Consumer<FolderProvider>(
            builder: (context, folderProvider, _) {
              final folderId = conversation.folderId;
              final folder = folderId == null ? null : folderProvider.getFolderById(folderId);
              final people = _people(context, conversation);
              final showNamedParticipants = ios && people.named.isNotEmpty && people.unnamed == 0 && !people.uncounted;
              final peopleLabel = showNamedParticipants
                  ? people.named.join(' · ')
                  : ConversationDetailMeta.peopleLabel(
                      people.named,
                      people.unnamed,
                      uncounted: people.uncounted,
                      summary: (first, others) => context.l10n.participantsSummary(first, others),
                      uncountedSummary: context.l10n.participantsSummaryUncounted,
                    );
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _whenChip(context, conversation),
                  if (conversation.captureCoverage == 'incomplete')
                    ConversationDetailChip(
                      key: const Key('conversation_partial_recording'),
                      icon: const Icon(Icons.mic_none_outlined),
                      label: context.l10n.partialRecording,
                    ),
                  // Only a filed conversation shows its folder; Move to Folder is in the ⋯ menu.
                  if (folder != null) _FolderChip(conversation: conversation, folder: folder),
                  if (peopleLabel != null)
                    _peopleChip(
                      context,
                      conversation,
                      peopleLabel,
                      ConversationDetailMeta.avatars(people.named, people.unnamed, uncounted: people.uncounted),
                    ),
                  if (recordings.isNotEmpty)
                    CaptureRecordingsChip(
                      recordings: recordings,
                      onTap: () {
                        trackConversationAction(
                          ConversationActionAction.recordingsOpen,
                          ConversationActionSurface.detailBody,
                        );
                        onOpenRecordings(recordings);
                      },
                    ),
                ],
              );
            },
          ),
          ConversationEntityChips(conversationId: conversation.id),
          if (es100Chapters.length > 1)
            _Es100ChaptersStrip(
              conversation: conversation,
              chapters: es100Chapters,
              onSelectChapter: onSelectEs100Chapter,
              onOpenAll: onOpenEs100Chapters,
            ),
        ],
      ),
    );
  }

  Widget _titleRow(BuildContext context, ConversationDetailProvider provider, ServerConversation conversation) {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final titleStyle = (ios ? HmType.cardTitle.copyWith(fontSize: 17) : OmiType.title1)
        .copyWith(height: ios ? 1.3 : 1.15, letterSpacing: -0.4);
    if (conversation.discarded) return Text(context.l10n.discardedConversation, style: titleStyle);
    return ConversationTitleField(
      focusNode: provider.titleFocusNode,
      controller: provider.titleController,
      style: titleStyle,
      displayText: (stored) => cleanConversationAsrStutter(presentableConversationTitle(conversation, title: stored)),
      hintText: cleanConversationAsrStutter(
        transcriptFallbackTitle(conversation) ??
            recordingFallbackTitle(conversation, context.l10n, dates: OmiDateFormat.of(context)),
      ),
    );
  }

  /// "Today 12:40 PM · 14m": when it started and how long it ran, the list row's length rule. A
  /// linked calendar event shows its logo and opens the event.
  Widget _whenChip(BuildContext context, ServerConversation conversation) {
    final dates = OmiDateFormat.of(context);
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final start = conversation.occurredAt;
    final seconds = conversation.getDurationInSeconds();
    final duration = ios && seconds > 0
        ? OmiDuration.long(seconds, context.l10n)
        : conversationDurationLabel(conversation, context.l10n);
    final label = ['${dates.dayHeader(start)} ${dates.time(start)}', if (duration.isNotEmpty) duration].join(' · ');
    final calendarEvent = conversation.calendarEvent;
    final chip = ConversationDetailChip(
      key: const Key('conversation_when'),
      icon: calendarEvent == null
          ? const Icon(Icons.calendar_today_outlined)
          : ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(3)),
              child: Image.asset('assets/integration_app_logos/google-calendar.png', width: 15, height: 15),
            ),
      label: label,
      outlined: !ios,
      color: ios ? HmColors.textSecondary : null,
    );
    if (calendarEvent == null) return Semantics(label: label, excludeSemantics: true, child: chip);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(onTap: () => _showCalendarEvent(context, calendarEvent), child: chip),
    );
  }

  /// Who spoke, by name only: the owner as "You" and named people, plus how many unnamed voices
  /// took part. When the transcript names nobody, a linked calendar event's attendees.
  static ({List<String> named, int unnamed, bool uncounted}) _people(
    BuildContext context,
    ServerConversation conversation,
  ) {
    final speakers = ConversationDetailMeta.participants(
      conversation.transcriptSegments,
      you: context.l10n.you,
      personName: (personId) => SharedPreferencesUtil().getPersonById(personId)?.name,
      speakers: conversation.speakerResolution,
    );
    if (speakers.named.isNotEmpty) return speakers;
    final attendees = (conversation.calendarEvent?.attendees ?? const []).map(_attendeeName).toList();
    return attendees.isEmpty ? speakers : (named: attendees, unnamed: 0, uncounted: false);
  }

  static String _attendeeName(String attendee) {
    if (attendee.contains('@')) {
      final local = attendee.split('@')[0];
      return local.isEmpty ? local : local[0].toUpperCase() + local.substring(1);
    }
    return attendee.split(' ')[0];
  }

  /// Who spoke: their avatars, overlapping, then "You + 1 other".
  Widget _peopleChip(BuildContext context, ServerConversation conversation, String label, List<String> avatars) {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    final chip = ConversationDetailChip(
      key: const Key('conversation_people'),
      icon: ios ? const Icon(Icons.account_circle_outlined) : _PeopleAvatars(avatars),
      label: label,
      startPadding: 6,
      outlined: !ios,
      color: ios ? HmColors.textSecondary : null,
    );
    final calendarEvent = conversation.calendarEvent;
    if (calendarEvent == null) return Semantics(label: label, excludeSemantics: true, child: chip);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(onTap: () => _showCalendarEvent(context, calendarEvent), child: chip),
    );
  }

  static void _showCalendarEvent(BuildContext context, CalendarEventLink calendarEvent) {
    final provider = context.read<ConversationDetailProvider>();
    showCalendarEventDetailsSheet(context, calendarEvent, onUnlink: provider.unlinkCalendarEvent);
  }
}

class _Es100ChaptersStrip extends StatefulWidget {
  const _Es100ChaptersStrip({
    required this.conversation,
    required this.chapters,
    this.onSelectChapter,
    this.onOpenAll,
  });

  final ServerConversation conversation;
  final List<ServerConversation> chapters;
  final ValueChanged<ServerConversation>? onSelectChapter;
  final VoidCallback? onOpenAll;

  @override
  State<_Es100ChaptersStrip> createState() => _Es100ChaptersStripState();
}

class _Es100ChaptersStripState extends State<_Es100ChaptersStrip> {
  final Map<String, GlobalKey> _pillKeys = {};

  @override
  void initState() {
    super.initState();
    _scrollToCurrent();
  }

  @override
  void didUpdateWidget(covariant _Es100ChaptersStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation.id != widget.conversation.id) {
      _scrollToCurrent();
    }
  }

  void _scrollToCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _pillKeys[widget.conversation.id]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: 0.5,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dates = OmiDateFormat.of(context);
    final chapters = widget.chapters;
    final totalSeconds = widget.conversation.displayTiming(es100Chapters: chapters).durationSeconds;
    final totalDuration = totalSeconds > 0 ? OmiDuration.compact(totalSeconds, context.l10n) : '';

    // Timeline bounds across all chapters.
    final earliestStart = chapters.first.occurredAt;
    DateTime latestEnd = earliestStart.add(const Duration(seconds: 1));
    for (final c in chapters) {
      final end = c.finishedAt ?? c.occurredAt.add(Duration(seconds: c.getDurationInSeconds()));
      if (end.isAfter(latestEnd)) latestEnd = end;
    }
    final spanMs = latestEnd.difference(earliestStart).inMilliseconds.clamp(1, 1 << 31);

    // Filter <60s micro-fragments out of the numbered pill strip unless currently viewed.
    final pillChapters = [
      for (final c in chapters)
        if (c.getDurationInSeconds() >= 60 || c.id == widget.conversation.id) c,
    ];

    Widget legendDot(Color color, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 4),
            Text(text, style: HmType.caption.copyWith(fontSize: 10, color: HmColors.textTertiary)),
          ],
        );

    return Padding(
      key: const Key('conversation_es100_strip'),
      padding: const EdgeInsets.only(top: OmiSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                totalDuration.isNotEmpty
                    ? (zh ? '整场 $totalDuration' : '$totalDuration total')
                    : context.l10n.episodePartsCount(pillChapters.length),
                style: HmType.caption.copyWith(color: HmColors.textSecondary, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              legendDot(HmColors.primaryFill, zh ? '当前' : 'Current'),
              const SizedBox(width: 8),
              legendDot(HmColors.primaryFill.withValues(alpha: 0.35), zh ? '有录音' : 'Speech'),
              const SizedBox(width: 8),
              legendDot(HmColors.divider, zh ? '静音' : 'Gap'),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            key: const Key('conversation_es100_timeline_bar'),
            height: 8,
            child: LayoutBuilder(builder: (context, constraints) {
              final width = constraints.maxWidth;
              if (width <= 0) return const SizedBox.shrink();
              return Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: HmColors.divider.withValues(alpha: 0.35),
                      borderRadius: OmiRadius.pillAll,
                    ),
                  ),
                  for (final c in chapters)
                    () {
                      final isCurrent = c.id == widget.conversation.id;
                      final isShort = c.getDurationInSeconds() < 60;
                      final cStart = c.occurredAt;
                      final cEnd = c.finishedAt ?? cStart.add(Duration(seconds: c.getDurationInSeconds()));
                      final left = ((cStart.difference(earliestStart).inMilliseconds / spanMs) * width)
                          .clamp(0.0, width - 3.0);
                      final rawW = ((cEnd.difference(cStart).inMilliseconds / spanMs) * width);
                      final segW = rawW.clamp(3.0, width - left);
                      final color = isCurrent
                          ? HmColors.primaryFill
                          : isShort
                              ? HmColors.recordingHeartTrace.withValues(alpha: 0.7)
                              : HmColors.primaryFill.withValues(alpha: 0.35);
                      return Positioned(
                        left: left,
                        width: segW,
                        top: 0,
                        bottom: 0,
                        child: GestureDetector(
                          onTap: widget.onSelectChapter == null ? null : () => widget.onSelectChapter!(c),
                          child: Container(
                            decoration: BoxDecoration(color: color, borderRadius: OmiRadius.pillAll),
                          ),
                        ),
                      );
                    }(),
                ],
              );
            }),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (index, c) in pillChapters.indexed)
                  () {
                    final isCurrent = c.id == widget.conversation.id;
                    final rawTitle = cleanConversationAsrStutter(presentableConversationTitle(c)).trim();
                    final fallbackTitle = cleanConversationAsrStutter(
                      transcriptFallbackTitle(c) ?? dates.time(c.occurredAt.toLocal()),
                    ).trim();
                    final pillTitle = rawTitle.isNotEmpty ? rawTitle : fallbackTitle;
                    return Padding(
                      key: _pillKeys.putIfAbsent(c.id, GlobalKey.new),
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: GestureDetector(
                        onTap: widget.onSelectChapter == null ? null : () => widget.onSelectChapter!(c),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isCurrent ? HmColors.primaryFill : HmColors.card,
                            borderRadius: OmiRadius.pillAll,
                            border: Border.all(
                              color: isCurrent ? HmColors.primaryFill : HmColors.divider,
                              width: 1,
                            ),
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 168),
                            child: Text(
                              '${index + 1} · $pillTitle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: HmType.caption.copyWith(
                                color: isCurrent ? HmColors.primaryInk : HmColors.textSecondary,
                                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                                fontFeatures: HmType.recordingDigits,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
                if (widget.onOpenAll != null)
                  GestureDetector(
                    onTap: widget.onOpenAll,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: HmColors.page,
                        borderRadius: OmiRadius.pillAll,
                      ),
                      child: Text(
                        zh ? '全部' : 'All',
                        style: HmType.caption.copyWith(color: HmColors.recordingLink, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Overlapping 22 pt circles, the first on top: the first person in the primary ink with a ring of
/// the page colour, the rest in a quieter grey.
class _PeopleAvatars extends StatelessWidget {
  const _PeopleAvatars(this.glyphs);

  final List<String> glyphs;

  static const double _diameter = 22;
  static const double _step = 15;

  @override
  Widget build(BuildContext context) {
    if (glyphs.isEmpty) return const Icon(Icons.people_outline);
    Widget circle(int index) {
      final first = index == 0;
      return Positioned(
        left: index * _step,
        child: Container(
          width: _diameter,
          height: _diameter,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: first ? OmiColors.accent : OmiColors.textPrimary.withValues(alpha: 0.32),
            border: first
                ? Border.all(color: OmiColors.surface0, width: 2, strokeAlign: BorderSide.strokeAlignOutside)
                : null,
          ),
          child: Text(
            glyphs[index],
            style: OmiType.caption.copyWith(
              color: first ? OmiColors.onAccent : OmiColors.textPrimary,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: _diameter + _step * (glyphs.length - 1),
      height: _diameter,
      // Painted last to first so the first person sits on top.
      child: Stack(clipBehavior: Clip.none, children: [for (var i = glyphs.length - 1; i >= 0; i--) circle(i)]),
    );
  }
}

/// The conversation's folder; opens the move-to-folder sheet. The folder glyph keeps its colour.
class _FolderChip extends StatelessWidget {
  const _FolderChip({required this.conversation, required this.folder});

  final ServerConversation conversation;
  final Folder folder;

  @override
  Widget build(BuildContext context) {
    final label = folder.localizedName(context);
    return Semantics(
      button: true,
      label: '${context.l10n.moveToFolder}: $label',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () {
          trackConversationAction(ConversationActionAction.moveFolder, ConversationActionSurface.detailBody);
          showConversationFolderSheet(context, conversation, source: 'detail_page_sheet');
        },
        child: ConversationDetailChip(
          key: const Key('conversation_folder'),
          icon: FaIcon(folderIconToFa(folder.icon), size: 13, color: folder.colorValue),
          label: label,
        ),
      ),
    );
  }
}

/// Moves [conversation] to a folder through the shared sheet and updates the
/// page immediately. Used by the header chip and the overflow menu.
Future<void> showConversationFolderSheet(
  BuildContext context,
  ServerConversation conversation, {
  required String source,
}) async {
  OmiHaptics.selection();
  final currentFolderId = conversation.folderId;
  PlatformManager.instance.analytics.conversationDetailFolderChipClicked(
    conversationId: conversation.id,
    currentFolderId: currentFolderId,
  );
  final folderProvider = Provider.of<FolderProvider>(context, listen: false);
  if (folderProvider.folders.isEmpty) {
    await folderProvider.loadFolders();
  }
  if (!context.mounted) return;
  final newFolderId = await showMoveToFolderSheet(
    context,
    conversationId: conversation.id,
    currentFolderId: currentFolderId,
    move: false,
  );
  if (newFolderId == null || !context.mounted) return;
  // Update locally at once for instant feedback; a failed move puts the old folder back and says so.
  final detailProvider = context.read<ConversationDetailProvider>();
  detailProvider.updateFolderIdLocally(newFolderId);
  final moved = await folderProvider.moveConversation(conversation.id, newFolderId);
  if (!context.mounted) return;
  if (!moved) {
    if (detailProvider.conversationOrNull?.id == conversation.id &&
        detailProvider.conversationOrNull?.folderId == newFolderId) {
      detailProvider.updateFolderIdLocally(currentFolderId);
    }
    OmiFeedback.error(
      context,
      context.l10n.failedToUpdateFolder,
      actionLabel: context.l10n.tryAgain,
      onAction: () => showConversationFolderSheet(context, conversation, source: source),
    );
    return;
  }
  PlatformManager.instance.analytics.conversationMovedToFolder(
    conversationId: conversation.id,
    fromFolderId: currentFolderId,
    toFolderId: newFolderId,
    source: source,
  );
}

/// Private or Shared, opened from the conversation's ⋯ menu.
abstract final class ConversationVisibilitySheet {
  static void show(BuildContext context, ServerConversation conversation) {
    final provider = context.read<ConversationDetailProvider>();

    Future<void> choose(BuildContext sheetContext, ConversationVisibility target) async {
      if (conversation.visibility == target) {
        Navigator.pop(sheetContext);
        return;
      }
      final previousVisibility = conversation.visibility;
      provider.updateVisibilityLocally(target);
      Navigator.pop(sheetContext);
      final success = await setConversationVisibility(conversation.id, visibility: target.value);
      if (!success) {
        provider.updateVisibilityLocally(previousVisibility);
        if (context.mounted) OmiFeedback.error(context, context.l10n.failedToSaveCheckConnection);
        return;
      }
      PlatformManager.instance.analytics.conversationVisibilityChanged(
        conversationId: conversation.id,
        fromVisibility: previousVisibility.value,
        toVisibility: target.value,
      );
      if (target == ConversationVisibility.shared && context.mounted) shareConversationLink(conversation);
    }

    showOmiSheet<void>(
      context: context,
      title: context.l10n.visibility,
      padding: const EdgeInsets.only(bottom: OmiSpacing.md),
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _option(
            icon: Icons.lock_outline,
            label: context.l10n.private,
            description: context.l10n.onlyYouCanSeeConversation,
            isSelected: conversation.visibility == ConversationVisibility.private_,
            onTap: () => choose(sheetContext, ConversationVisibility.private_),
          ),
          _option(
            icon: Icons.public,
            label: context.l10n.shared,
            description: context.l10n.anyoneWithLinkCanView,
            isSelected: conversation.visibility == ConversationVisibility.shared,
            onTap: () => choose(sheetContext, ConversationVisibility.shared),
          ),
        ],
      ),
    );
  }

  static Widget _option({
    required IconData icon,
    required String label,
    required String description,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: isSelected,
      child: InkWell(
        onTap: onTap,
        borderRadius: OmiRadius.mdAll,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.xxs),
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: 14),
          decoration: BoxDecoration(
            color: isSelected ? OmiColors.surface2 : Colors.transparent,
            borderRadius: OmiRadius.mdAll,
            border: isSelected ? Border.all(color: OmiColors.border) : null,
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: isSelected ? OmiColors.textPrimary : OmiColors.textTertiary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: OmiType.callout.copyWith(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(description, style: OmiType.footnote.copyWith(color: OmiColors.textTertiary)),
                  ],
                ),
              ),
              if (isSelected) Icon(Icons.check_circle, color: OmiColors.textPrimary, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/pages/conversation_detail/recording_highlight.dart';
import 'package:omi/pages/es100/health_cards.dart';
import 'package:omi/pages/es100/health_page.dart';
import 'package:omi/pages/workshop/workshop_page.dart';
import 'package:omi/services/es100/health.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/audio/conversation_playback_controller.dart';
import 'package:omi/utils/l10n_extensions.dart';

class RecordingState extends StatelessWidget {
  const RecordingState({
    super.key,
    required this.conversation,
    required this.health,
    required this.heart,
    required this.playback,
    required this.onPlay,
    this.footer,
  });

  final ServerConversation conversation;
  final Es100HealthController health;
  final List<Es100HealthSample> heart;
  final ConversationPlaybackController playback;
  final ValueChanged<TranscriptSegment> onPlay;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final origin = conversation.startedAt;
    if (origin == null || conversation.isLocked) return const SizedBox.shrink();
    final window = Es100HealthController.recordingWindow(conversation);
    final start = window?.start ?? conversation.occurredAt.toLocal();
    final end = window?.end;
    final crossesMidnight = end != null && !DateUtils.isSameDay(start, end);
    final nextDay = DateTime(start.year, start.month, start.day + 1);
    final days = [start, if (crossesMidnight) end];
    final stress = health.samplesDuring(conversation, Es100HealthMetric.stress);
    final mood = health.samplesDuring(conversation, Es100HealthMetric.mood);
    final mean = heart.isEmpty ? null : (heart.fold(0, (total, point) => total + point.value) / heart.length).round();
    final peak = heart.isEmpty ? null : heart.reduce((a, b) => b.value > a.value ? b : a);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final hasWindow = end != null && end.isAfter(start);
    DateTime? through(DateTime date) => crossesMidnight && date == start ? nextDay : end;
    final loading =
        hasWindow && days.any((date) => health.loadingFor(date) || health.needsDay(date, through: through(date)));
    final failedDays = days.where((date) {
      final errors = health.recordFor(date)?.data.errors;
      return health.errorFor(date) != null ||
          (errors?.containsKey(Es100HealthMetric.heart) ?? false) ||
          (errors?.containsKey(Es100HealthMetric.stress) ?? false) ||
          (errors?.containsKey(Es100HealthMetric.mood) ?? false);
    }).toList();
    final peakOffset = peak == null ? null : peak.timestamp - origin.millisecondsSinceEpoch / 1000;
    final highlight = conversation.structured.isHighlight
        ? selectRecordingHighlight(conversation, preferredOffset: peakOffset)
        : null;
    final quoted = highlight?.segment;
    final peakInQuote = quoted != null && peakOffset != null && quoted.start <= peakOffset && peakOffset < quoted.end;
    final previous = peak == null
        ? null
        : heart.where((point) => point.timestamp == peak.timestamp - Duration.secondsPerMinute).firstOrNull;
    final following = peak == null
        ? null
        : heart.where((point) => point.timestamp == peak.timestamp + Duration.secondsPerMinute).firstOrNull;
    final metrics = [
      if (mean != null && peak != null)
        (chinese ? '心率 均／峰' : 'Heart rate avg/peak', '$mean/${peak.value}', HmColors.text),
      if (stress.isNotEmpty) (context.l10n.es100Stress, '${stress.last.value}', HmColors.text),
      if (mood.isNotEmpty) (context.l10n.es100Mood, es100MoodLabel(context, mood.last.value), HmColors.methodologyInk),
    ];
    final compactSingleRow =
        quoted == null && mean == null && !loading && failedDays.isEmpty && metrics.length <= 2;
    if (metrics.isEmpty && quoted == null && !loading && failedDays.isEmpty) {
      if (footer == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: HmCard(
          corners: HmCard.radiusMd,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          margin: EdgeInsets.zero,
          child: footer!,
        ),
      );
    }
    if (compactSingleRow) {
      final compactRow = Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(child: Icon(Icons.auto_awesome_rounded, size: 14, color: HmColors.accent)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  chinese ? '当时状态' : 'During the recording',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HmColors.textSecondary),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (label, value, color) in metrics)
                DecoratedBox(
                  decoration: BoxDecoration(color: HmColors.chipBg, borderRadius: OmiRadius.pillAll),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    child: Text(
                      '$label · $value',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: color,
                        fontFeatures: HmType.recordingDigits,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: HmCard(
          corners: footer != null ? HmCard.radiusMd : HmCard.radiusSm,
          padding: footer != null
              ? const EdgeInsets.fromLTRB(14, 12, 14, 10)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          margin: EdgeInsets.zero,
          child: footer == null
              ? compactRow
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    compactRow,
                    Divider(color: HmColors.divider, height: OmiSpacing.lg, thickness: .5),
                    footer!,
                  ],
                ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: HmCard(
        corners: HmCard.radiusMd,
        padding: EdgeInsets.fromLTRB(14, 14, 14, footer != null ? 10 : 14),
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ExcludeSemantics(child: Icon(Icons.auto_awesome_rounded, size: 16, color: HmColors.accent)),
                const SizedBox(width: OmiSpacing.xs),
                Expanded(
                  child: Text(chinese ? '当时状态' : 'During the recording',
                      style: HmType.unit.copyWith(color: HmColors.recordingLink, fontWeight: FontWeight.w600)),
                ),
                if (heart.isNotEmpty)
                  ListenableBuilder(
                    listenable: Listenable.merge([playback, playback.wallPosition]),
                    builder: (context, _) {
                      if (playback.isLoaded && !playback.isMapped) return const SizedBox.shrink();
                      final timestamp = origin.millisecondsSinceEpoch / 1000 + playback.wallPosition.value;
                      final point = heart
                          .where((point) =>
                              point.timestamp <= timestamp && timestamp < point.timestamp + Duration.secondsPerMinute)
                          .lastOrNull;
                      final heartRateLabel = point == null ? null : '${point.value} BPM';
                      return heartRateLabel == null
                          ? const SizedBox.shrink()
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                color: HmColors.recordingHeartTrace.withValues(alpha: 0.24),
                                borderRadius: OmiRadius.pillAll,
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: OmiSpacing.xs, vertical: OmiSpacing.xxs),
                                child: Semantics(
                                  label: context.l10n.es100LatestHeartRate,
                                  value: heartRateLabel,
                                  child: Text(heartRateLabel,
                                      style: HmType.caption.copyWith(
                                        color: HmColors.recordingPeak,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: HmType.recordingDigits,
                                      )),
                                ),
                              ),
                            );
                    },
                  ),
              ],
            ),
            if (metrics.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: OmiSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (index, (label, value, color)) in metrics.indexed)
                      Expanded(
                        child: Container(
                          decoration: index == 0
                              ? null
                              : BoxDecoration(
                                  border: BorderDirectional(start: BorderSide(color: HmColors.divider, width: .5)),
                                ),
                          padding:
                              EdgeInsetsDirectional.only(start: index == 0 ? 0 : OmiSpacing.sm, end: OmiSpacing.xs),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label, style: HmType.caption),
                              const SizedBox(height: OmiSpacing.xxs),
                              Text(value,
                                  style: HmType.cardTitle.copyWith(color: color, fontFeatures: HmType.recordingDigits)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                  child: OmiSpinner(size: OmiSpinnerSize.small),
                ),
              )
            else if (failedDays.isNotEmpty)
              OmiErrorState(
                message: context.l10n.failedTryAgain,
                onRetry: () => Future.wait(failedDays.map(health.refreshDay)),
              ),
            if (quoted != null) ...[
              Divider(color: HmColors.divider, height: OmiSpacing.lg, thickness: .5),
              Text(
                [
                  '${OmiDateFormat.of(context).time(origin.toLocal().add(Duration(milliseconds: (quoted.start * 1000).round())))} · “${quoted.text.trim()}”',
                  if (peakInQuote && peak != null && previous != null && previous.value < peak.value)
                    chinese
                        ? '心率由上一分钟的 ${previous.value} 升至 ${peak.value} BPM'
                            '${following == null ? '。' : '，下一分钟为 ${following.value} BPM。'}'
                        : 'Heart rate rose from ${previous.value} to ${peak.value} BPM'
                            '${following == null ? '.' : ' and measured ${following.value} BPM a minute later.'}',
                ].join(chinese ? '。' : '. '),
                style: HmType.unit.copyWith(height: 1.55),
              ),
              Wrap(
                children: [
                  if (conversation.hasAudio())
                    TextButton(
                      onPressed: () => onPlay(quoted),
                      child: Text(chinese ? '听原声' : 'Play excerpt'),
                    ),
                  if (highlight != null && highlight.segmentIds.every((id) => id.isNotEmpty))
                    RecordingDraftButton(
                      conversationId: conversation.id,
                      segmentIds: highlight.segmentIds,
                      excerpt: quoted.text,
                    ),
                ],
              ),
            ] else if (mean != null && peak != null && footer == null) ...[
              Divider(color: HmColors.divider, height: OmiSpacing.lg, thickness: .5),
              Text(
                chinese
                    ? '平均心率 $mean BPM，${OmiDateFormat.of(context).time(DateTime.fromMillisecondsSinceEpoch(peak.timestamp * 1000))} 峰值达 ${peak.value} BPM。'
                    : 'Avg heart rate $mean BPM, peaking at ${peak.value} BPM at ${OmiDateFormat.of(context).time(DateTime.fromMillisecondsSinceEpoch(peak.timestamp * 1000))}.',
                style: HmType.unit.copyWith(height: 1.55),
              ),
            ],
            if (footer != null) ...[
              Divider(color: HmColors.divider, height: OmiSpacing.lg, thickness: .5),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}

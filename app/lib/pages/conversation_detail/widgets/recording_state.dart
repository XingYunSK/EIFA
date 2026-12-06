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
  });

  final ServerConversation conversation;
  final Es100HealthController health;
  final List<Es100HealthSample> heart;
  final ConversationPlaybackController playback;
  final ValueChanged<TranscriptSegment> onPlay;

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
    final quoted = conversation.structured.isHighlight
        ? selectRecordingHighlight(conversation, preferredOffset: peakOffset)?.segment
        : null;
    final peakInQuote = quoted != null && peakOffset != null && quoted.start <= peakOffset && peakOffset < quoted.end;
    final previous = peak == null
        ? null
        : heart.where((point) => point.timestamp == peak.timestamp - Duration.secondsPerMinute).firstOrNull;
    final following = peak == null
        ? null
        : heart.where((point) => point.timestamp == peak.timestamp + Duration.secondsPerMinute).firstOrNull;
    if (health.device == null && peak == null && quoted == null) return const SizedBox.shrink();
    final hasReadings = peak != null || stress.isNotEmpty || mood.isNotEmpty;
    final hasSnapshots = days.every((date) {
      final cutoff = through(date);
      final record = health.recordFor(date);
      return record != null && (cutoff == null || !record.readAt.isBefore(cutoff));
    });
    final String emptyMessage;
    if (!hasWindow) {
      emptyMessage =
          chinese ? '录音起止时间不完整，无法匹配健康采样' : 'Recording times are incomplete, so health samples cannot be matched.';
    } else if (!hasSnapshots) {
      emptyMessage = health.connected
          ? (chinese ? '尚未读取这段录音的健康数据' : 'Health data for this recording has yet to be read.')
          : (chinese ? '手环未连接，无法读取这段录音的健康数据' : 'Connect the band to read health data for this recording.');
    } else {
      emptyMessage = chinese ? '这段录音的时间范围内没有健康采样' : 'There are no health samples within this recording’s time range.';
    }
    final metrics = [
      (chinese ? '心率 均／峰' : 'Heart rate avg/peak', peak == null ? '—' : '$mean/${peak.value}', HmColors.text),
      (context.l10n.es100Stress, stress.isEmpty ? '—' : '${stress.last.value}', HmColors.text),
      (context.l10n.es100Mood, mood.isEmpty ? '—' : es100MoodLabel(context, mood.last.value), HmColors.methodologyInk),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: OmiSpacing.md),
      child: HmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ExcludeSemantics(child: Icon(Icons.auto_awesome_rounded, size: 16, color: HmColors.recordingLink)),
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
                                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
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
            if (hasReadings)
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
                                  border: BorderDirectional(start: BorderSide(color: HmColors.divider)),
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
              const LinearProgressIndicator()
            else if (failedDays.isNotEmpty)
              OmiErrorState(
                message: context.l10n.failedTryAgain,
                onRetry: () => Future.wait(failedDays.map(health.refreshDay)),
              )
            else if (health.device != null && !hasReadings)
              Padding(
                padding: const EdgeInsets.only(top: OmiSpacing.sm),
                child: Text(emptyMessage, style: HmType.caption),
              ),
            if (quoted != null) ...[
              Divider(color: HmColors.divider, height: OmiSpacing.lg),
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
                  RecordingDraftButton(
                    conversationId: conversation.id,
                    segmentId: quoted.id,
                    excerpt: quoted.text,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

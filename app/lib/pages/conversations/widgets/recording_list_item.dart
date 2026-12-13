import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:omi/models/local_recording.dart';
import 'package:omi/pages/on_device/on_device_queue_banner.dart';
import 'package:omi/pages/conversations/recording_detail/recording_detail_sheet.dart';
import 'package:omi/providers/local_recordings_provider.dart';
import 'package:omi/providers/usage_provider.dart';
import 'package:omi/services/on_device/on_device_transcription_controller.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// A row in the conversations list for a batch/offline-mode recording captured
/// locally. Unlike a conversation it has no title/icon yet — it shows the
/// recording's time + duration, its state, and an inline play/pause button that
/// decodes and plays the local audio on device. Tapping opens a floating
/// playback sheet (transcribe, share, delete).
class RecordingListItem extends StatelessWidget {
  final LocalRecording recording;
  final bool todayTimeline;

  const RecordingListItem({super.key, required this.recording, this.todayTimeline = false});

  (Color, String) _status(BuildContext context) {
    final l = context.l10n;
    switch (recording.state) {
      case LocalRecordingState.uploading:
        return (OmiColors.textSecondary, l.syncStatusBackingUp);
      case LocalRecordingState.processing:
        return (OmiColors.textTertiary, l.syncStatusUploaded);
      case LocalRecordingState.failed:
        return (OmiColors.danger, l.failedStatus);
      case LocalRecordingState.pending:
        return (OmiColors.textTertiary, l.privateAndSecureOnDevice);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<LocalRecordingsProvider>(
      builder: (context, provider, _) {
        final (statusColor, statusLabel) = _status(context);
        final isPlaying = provider.isPlaying(recording);
        final timeStr = OmiDateFormat.of(context).time(recording.startedAt);
        final duration = OmiDuration.compact(recording.seconds, context.l10n);
        final compact = todayTimeline && defaultTargetPlatform == TargetPlatform.iOS;
        final needsAttention = todayTimeline &&
            (recording.state == LocalRecordingState.pending || recording.state == LocalRecordingState.failed);

        return Padding(
          padding: todayTimeline ? const EdgeInsets.only(top: 12) : const EdgeInsets.only(top: 12, left: 16, right: 16),
          child: Container(
            width: double.maxFinite,
            decoration: BoxDecoration(
              color: needsAttention ? HmColors.warning.withValues(alpha: 0.12) : OmiColors.surface1,
              borderRadius: OmiRadius.xlAll,
              border: needsAttention ? Border.all(color: HmColors.warning.withValues(alpha: 0.42)) : null,
            ),
            child: ClipRRect(
              borderRadius: OmiRadius.xlAll,
              child: Dismissible(
                key: ValueKey('rec_${recording.id}'),
                direction: recording.isBusy || provider.isActivePhoneBatch(recording)
                    ? DismissDirection.none
                    : DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  color: OmiColors.danger,
                  padding: const EdgeInsets.only(right: 20),
                  child: const Icon(Icons.delete, color: Colors.white),
                ),
                // The file on this phone may be the only copy of the audio: deleting it cannot be
                // undone, so the swipe always confirms (tokens audit #1, docs/ux-contract.md §4).
                confirmDismiss: (_) async {
                  final confirmed = await showOmiConfirm(
                    context,
                    title: context.l10n.deleteRecording,
                    message: context.l10n.thisCannotBeUndone,
                    confirmLabel: context.l10n.delete,
                    destructive: true,
                  );
                  if (confirmed && context.mounted) {
                    final deleted = await provider.delete(recording);
                    if (!deleted && context.mounted) {
                      OmiFeedback.error(context, context.l10n.anErrorOccurredTryAgain);
                    }
                  }
                  return false;
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showRecordingDetailSheet(context, recording),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 18),
                    child: Row(
                      children: [
                        if (!compact) ...[
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(color: OmiColors.surface2, borderRadius: OmiRadius.mdAll),
                            child: Icon(Icons.graphic_eq, color: OmiColors.textTertiary, size: 20),
                          ),
                          const SizedBox(width: 14),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                todayTimeline && !compact ? duration : '$timeStr · $duration',
                                maxLines: compact ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: compact ? HmType.caption : OmiType.callout.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 3),
                              _OnDeviceStatus(
                                recording: recording,
                                fallback: Text(
                                  statusLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: HmType.caption.copyWith(color: statusColor),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (recording.state == LocalRecordingState.pending ||
                            recording.state == LocalRecordingState.failed)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                            child: OmiButton.secondary(
                              size: OmiButtonSize.compact,
                              label: recording.state == LocalRecordingState.failed
                                  ? context.l10n.retry
                                  : context.l10n.processNow,
                              icon: recording.state == LocalRecordingState.failed
                                  ? Icons.refresh_rounded
                                  : Icons.cloud_upload_outlined,
                              onPressed: () => _upload(context, provider, recording),
                            ),
                          ),
                        const SizedBox(width: 10),
                        OmiIconButton.filled(
                          key: ValueKey('rec_play_${recording.id}'),
                          icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow, size: 24),
                          label: isPlaying ? context.l10n.pause : context.l10n.play,
                          diameter: kOmiMinTapTarget,
                          fillColor: OmiColors.surface2,
                          onPressed: () => provider.togglePlayback(recording),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _upload(BuildContext context, LocalRecordingsProvider provider, LocalRecording recording) async {
    final outcome = await provider.upload(recording);
    if (!context.mounted) return;
    switch (outcome) {
      case LocalUploadOutcome.fairUseLimited:
        OmiFeedback.error(context, context.l10n.fairUseBudgetExhausted);
      case LocalUploadOutcome.backendBusy:
        OmiFeedback.error(context, context.l10n.msgUploadFileFailed);
      case LocalUploadOutcome.failed:
        OmiFeedback.error(context, context.l10n.anErrorOccurredTryAgain);
      case LocalUploadOutcome.busy:
      case LocalUploadOutcome.started:
        break;
    }
  }
}

/// A pending recording's on-device status ("Waiting for charger") while the on-device flag is on;
/// otherwise [fallback], the row's usual status line.
class _OnDeviceStatus extends StatelessWidget {
  const _OnDeviceStatus({required this.recording, required this.fallback});

  final LocalRecording recording;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    if (recording.state != LocalRecordingState.pending) return fallback;
    final controller = OnDeviceTranscriptionController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isActive) return fallback;
        final atCap = context.select<UsageProvider, bool>((p) => p.isOutOfCredits);
        return onDeviceRecordingChip(context, controller, atCap: atCap) ?? fallback;
      },
    );
  }
}

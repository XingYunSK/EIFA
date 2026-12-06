import 'package:flutter/material.dart';
import 'package:omi/providers/capture_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

Future<bool> finishPhoneBatchWithPrompt(BuildContext context, CaptureProvider provider) async {
  final chinese = Localizations.localeOf(context).languageCode == 'zh';
  final save = await showOmiSheet<bool>(
    context: context,
    title: chinese ? '结束手机录音' : 'Finish phone recording',
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.only(bottom: OmiSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: OmiSpacing.md),
            child: Text(chinese ? '保存后会上传并整理成今日记录。' : 'Save to upload and add it to today’s records.'),
          ),
          OmiButton(label: context.l10n.save, onPressed: () => Navigator.pop(sheetContext, true), expand: true),
          const SizedBox(height: OmiSpacing.xs),
          OmiButton.destructive(
            label: chinese ? '放弃录音' : 'Discard recording',
            onPressed: () => Navigator.pop(sheetContext, false),
            expand: true,
          ),
          const SizedBox(height: OmiSpacing.xs),
          OmiButton.tertiary(label: context.l10n.cancel, onPressed: () => Navigator.pop(sheetContext), expand: true),
        ],
      ),
    ),
  );
  if (!context.mounted || save == null) return false;
  if (!save) {
    final confirmed = await showOmiConfirm(
      context,
      title: chinese ? '放弃这段录音？' : 'Discard this recording?',
      message: context.l10n.thisCannotBeUndone,
      confirmLabel: chinese ? '放弃' : 'Discard',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return false;
  }
  try {
    final resolved = await provider.finishPhoneBatchRecording(save: save);
    if (!context.mounted) return resolved;
    if (!resolved) OmiFeedback.error(context, context.l10n.anErrorOccurredTryAgain);
    return resolved;
  } catch (_) {
    if (context.mounted) OmiFeedback.error(context, context.l10n.anErrorOccurredTryAgain);
    return false;
  }
}

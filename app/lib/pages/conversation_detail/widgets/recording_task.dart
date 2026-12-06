import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/http/api/action_items.dart';
import 'package:omi/backend/schema/gen/action_items_folders_wire.g.dart' show GeneratedEvidenceRef;
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/providers/action_items_provider.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

Future<void> addRecordingTask(
  BuildContext context, {
  required String conversationId,
  required List<TranscriptSegment> lines,
  required String initialDescription,
  VoidCallback? onSaved,
}) async {
  final form = GlobalKey<FormState>();
  String? description;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => OmiDialogCard(
      title: context.l10n.addTask,
      content: Form(
        key: form,
        child: TextFormField(
          minLines: 2,
          maxLines: 4,
          maxLength: 4096,
          initialValue: initialDescription.characters.take(4096).toString(),
          validator: (value) => value == null || value.trim().isEmpty ? context.l10n.failedTryAgain : null,
          onSaved: (value) => description = value?.trim(),
        ),
      ),
      actions: [
        OmiDialogAction(label: context.l10n.cancel, onPressed: () => Navigator.pop(context)),
        OmiDialogAction(
          label: context.l10n.save,
          isDefault: true,
          onPressed: () {
            if (!form.currentState!.validate()) return;
            form.currentState!.save();
            Navigator.pop(context, true);
          },
        ),
      ],
    ),
  );
  if (accepted != true || !context.mounted || description == null) return;
  final provider = context.read<ActionItemsProvider?>();
  final l10n = context.l10n;
  try {
    final item = await createActionItem(
      description: description!,
      conversationId: conversationId,
      provenance: [
        for (final line in lines)
          GeneratedEvidenceRef(
            id: conversationId,
            scope: 'canonical',
            kind: 'conversation',
            transcriptSegmentIds: [line.id],
            startSeconds: line.start,
            endSeconds: line.end,
          ),
      ],
    );
    if (!context.mounted) return;
    if (item == null) {
      OmiFeedback.error(context, l10n.failedTryAgain);
    } else {
      unawaited(provider?.receiveSavedTask(item.id));
      onSaved?.call();
      OmiFeedback.confirm(context, l10n.saved);
    }
  } catch (_) {
    if (context.mounted) OmiFeedback.error(context, l10n.failedTryAgain);
  }
}

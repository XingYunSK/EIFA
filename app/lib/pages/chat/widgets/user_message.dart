import 'package:flutter/material.dart';

import 'package:omi/backend/schema/message.dart';
import 'package:omi/pages/chat/widgets/files_handler_widget.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/widgets/extensions/string.dart';
import 'package:omi/widgets/text_selection_controls.dart';

class HumanMessage extends StatelessWidget {
  final ServerMessage message;
  final Function(String)? onAskOmi;
  final bool standalone;

  const HumanMessage({super.key, required this.message, this.onAskOmi, this.standalone = false});

  @override
  Widget build(BuildContext context) {
    String text = message.text.decodeString;
    String? contextText;
    String messageText = text;

    final contextRegex = RegExp(r'^Context: "([\s\S]+?)"\n\n');
    final match = contextRegex.firstMatch(text);

    if (match != null) {
      contextText = match.group(1);
      messageText = text.substring(match.end);
    }

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FilesHandlerWidget(message: message),
          if (contextText != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6.0, right: 4.0),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 300),
                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.subdirectory_arrow_right, size: 14, color: OmiColors.textTertiary),
                    const SizedBox(width: OmiSpacing.xs),
                    Flexible(
                      child: Text(
                        contextText.length > 50 ? '${contextText.substring(0, 50)}…' : contextText,
                        style: OmiType.footnote.copyWith(color: OmiColors.textTertiary),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: standalone ? HmColors.text : OmiColors.messageSurface,
                  borderRadius: standalone
                      ? const BorderRadiusDirectional.only(
                          topStart: Radius.circular(22),
                          topEnd: Radius.circular(6),
                          bottomStart: Radius.circular(22),
                          bottomEnd: Radius.circular(22),
                        )
                      : OmiRadius.lgAll,
                ),
                padding: EdgeInsets.symmetric(horizontal: standalone ? 14 : 16, vertical: standalone ? 10 : 14),
                child: SelectableText(
                  messageText.trimRight(),
                  style: standalone
                      ? HmType.body.copyWith(fontSize: 14, color: HmColors.card, fontWeight: FontWeight.w400, height: 1.48)
                      : OmiType.callout.copyWith(height: 1.4),
                  contextMenuBuilder: (context, editableTextState) {
                    return omiSelectionMenuBuilder(context, editableTextState, (text) {
                      onAskOmi?.call(text);
                    });
                  },
                ),
              ),
            ],
          ),
          if (standalone)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: OmiSpacing.xxs, end: OmiSpacing.xxs),
              child: Text(OmiDateFormat.of(context).time(message.createdAt.toLocal()), style: HmType.caption),
            ),
        ],
      ),
    );
  }
}

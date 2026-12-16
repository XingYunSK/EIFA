import 'package:flutter/material.dart';

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

Widget getMarkdownWidget(
  BuildContext context,
  String message, {
  Function(String)? onAskOmi,
  bool standalone = false,
  bool showTaskActions = false,
}) {
  final body = standalone ? HmType.body.copyWith(height: 1.58) : OmiType.callout.copyWith(height: 1.4);
  return MarkdownBody(
    data: message.trimRight(),
    selectable: false,
    builders: {
      if (showTaskActions) ...{
        'ul': _ChatTaskListBuilder(body),
        'ol': _ChatTaskListBuilder(body),
      },
    },
    styleSheet: MarkdownStyleSheet(
      p: body,
      // Links are neutral (INV-UI-1): white and underlined, not a blue accent.
      a: TextStyle(color: OmiColors.textPrimary, decoration: TextDecoration.underline),
      listBullet: standalone ? body.copyWith(color: HmColors.methodologyInk) : OmiType.callout,
      blockquote: OmiType.callout.copyWith(height: 1.4, backgroundColor: Colors.transparent),
      blockquoteDecoration: BoxDecoration(color: OmiColors.surface2, borderRadius: OmiRadius.smAll),
      code: TextStyle(
        color: OmiColors.textPrimary,
        backgroundColor: Colors.transparent,
        fontFamily: 'monospace',
      ),
      codeblockDecoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.smAll),
    ),
    onTapLink: (text, href, title) {
      if (href != null) {
        launchUrl(Uri.parse(href));
      }
    },
  );
}

/// Flat answer lists have individual task actions. Returning null lets Markdown render lists
/// containing nested blocks, links, media, or checkboxes with their usual behavior.
class _ChatTaskListBuilder extends MarkdownElementBuilder {
  _ChatTaskListBuilder(this.body);

  final TextStyle body;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final items = <TextSpan>[];
    for (final node in element.children ?? const <md.Node>[]) {
      if (node is! md.Element || node.tag != 'li') return null;
      final children = node.children ?? const <md.Node>[];
      // A list with blank lines around its items has a paragraph inside each li.
      final content =
          children.length == 1 && children.single is md.Element && (children.single as md.Element).tag == 'p'
              ? (children.single as md.Element).children ?? const <md.Node>[]
              : children;
      final spans = _inlineSpans(content);
      if (spans == null) return null;
      final item = TextSpan(children: spans, style: body);
      if (item.toPlainText().trim().isEmpty) return null;
      items.add(item);
    }
    if (items.isEmpty) return null;
    final ordinal = element.tag == 'ol' ? int.tryParse(element.attributes['start'] ?? '') ?? 1 : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, color: HmColors.divider),
        for (final (index, item) in items.indexed) ...[
          _ChatTaskListRow(
            key: ValueKey((index, item.toPlainText())),
            label: ordinal == null ? '•' : '${ordinal + index}.',
            item: item,
          ),
          Divider(height: 1, color: HmColors.divider),
        ],
      ],
    );
  }

  List<InlineSpan>? _inlineSpans(List<md.Node> nodes) {
    final spans = <InlineSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        spans.add(TextSpan(text: node.text.replaceAll('\n', ' ')));
        continue;
      }
      if (node is! md.Element) return null;
      if (node.tag == 'br') {
        spans.add(const TextSpan(text: '\n'));
        continue;
      }
      final style = switch (node.tag) {
        'strong' => const TextStyle(fontWeight: FontWeight.w700),
        'em' => const TextStyle(fontStyle: FontStyle.italic),
        'code' => const TextStyle(fontFamily: 'monospace'),
        'del' => const TextStyle(decoration: TextDecoration.lineThrough),
        _ => null,
      };
      if (style == null) return null;
      final children = _inlineSpans(node.children ?? const <md.Node>[]);
      if (children == null) return null;
      spans.add(TextSpan(style: style, children: children));
    }
    return spans;
  }
}

class _ChatTaskListRow extends StatelessWidget {
  const _ChatTaskListRow({super.key, required this.label, required this.item});

  final String label;
  final TextSpan item;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Text(label, style: HmType.body.copyWith(color: HmColors.methodologyInk))),
          const SizedBox(width: OmiSpacing.xs),
          Expanded(child: Text.rich(item)),
        ],
      ),
    );
  }
}

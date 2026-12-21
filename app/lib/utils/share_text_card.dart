import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/share_sheet.dart';

Future<void> shareTextCard(
  BuildContext context, {
  required String title,
  required String text,
  required String filename,
  Rect? origin,
}) async {
  const width = 640.0;
  const inset = 42.0;
  const bodyWidth = width - inset * 2;
  const pageBodyHeight = 1250.0;
  final dark = Theme.of(context).brightness == Brightness.dark;
  final foreground = dark
      ? const Color(0xffedf0f8)
      : const Color(0xff1d2436); // omi-ux-allow: color-literal -- exported share-card contrast palette
  final background = dark
      ? const Color(0xff1c2131)
      : const Color(0xfff7f6fd); // omi-ux-allow: color-literal -- exported share-card background palette
  final direction = Directionality.of(context);
  final locale = Localizations.localeOf(context);
  final brandTitle = context.l10n.appTitle;
  TextPainter layout(String content, TextStyle style, {int? lines}) => TextPainter(
        text: TextSpan(text: content, style: style),
        textDirection: direction,
        locale: locale,
        maxLines: lines,
        ellipsis: lines == null ? null : '…',
      )..layout(maxWidth: bodyWidth);

  const brandStyle = TextStyle(
      color: Color(0xff6671cd),
      fontSize: 22,
      fontWeight: FontWeight.w700); // omi-ux-allow: color-literal,font-size-literal -- fixed raster export typography
  final titleStyle = TextStyle(
      color: foreground,
      fontSize: 34,
      fontWeight: FontWeight.w700,
      height: 1.25); // omi-ux-allow: font-size-literal -- fixed raster export typography
  final bodyStyle = TextStyle(
      color: foreground,
      fontSize: 23,
      height: 1.5); // omi-ux-allow: font-size-literal -- fixed raster export typography
  final files = <XFile>[];
  var remaining = text.trim();
  while (remaining.isNotEmpty) {
    final measured = layout(remaining, bodyStyle);
    final lines = measured.computeLineMetrics();
    final lastFitting = lines.lastWhere((line) => line.baseline + line.descent <= pageBodyHeight);
    final split = lines.last == lastFitting
        ? remaining.length
        : measured
            .getLineBoundary(
              measured.getPositionForOffset(Offset(lastFitting.left, lastFitting.baseline - lastFitting.ascent / 2)),
            )
            .end;
    measured.dispose();
    if (split <= 0) throw StateError('Unable to lay out the share card');
    final body = layout(remaining.substring(0, split).trimRight(), bodyStyle);
    remaining = remaining.substring(split).trimLeft();
    final masthead = layout(brandTitle, brandStyle, lines: 1);
    final heading = layout(title, titleStyle, lines: 3);
    final height = (inset * 2 + masthead.height + heading.height + body.height + 32).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, width, height.toDouble()), Paint()..color = background);
    masthead.paint(canvas, const Offset(inset, inset));
    heading.paint(canvas, Offset(inset, inset + masthead.height + 12));
    body.paint(canvas, Offset(inset, inset + masthead.height + heading.height + 32));
    masthead.dispose();
    heading.dispose();
    body.dispose();
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width.toInt(), height);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('Unable to encode the share card');
        files.add(XFile.fromData(png.buffer.asUint8List(), mimeType: 'image/png'));
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
  if (!context.mounted || files.isEmpty) return;
  await SharePlus.instance.share(ShareParams(
    files: files,
    fileNameOverrides: [for (final index in files.indexed) '$filename-${index.$1 + 1}.png'],
    sharePositionOrigin: origin ?? shareSheetOrigin(),
  ));
}

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omi/gen/assets.gen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final size in [16, 120]) {
    for (final color in [const ui.Color(0xFF000000), const ui.Color(0xFFFFFFFF)]) {
      test('brand logo retains its silhouette when tinted $color at ${size}px', () async {
        final data = await rootBundle.load(Assets.images.hollamuseLogo.path);
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
        final frame = await codec.getNextFrame();
        final source = frame.image;
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawImageRect(
          source,
          ui.Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
          ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
          ui.Paint()..colorFilter = ui.ColorFilter.mode(color, ui.BlendMode.srcIn),
        );
        final picture = recorder.endRecording();
        final rendered = await picture.toImage(size, size);
        final pixels = (await rendered.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        var transparent = 0;
        var opaque = 0;
        for (var i = 3; i < pixels.lengthInBytes; i += 4) {
          final alpha = pixels.getUint8(i);
          if (alpha == 0) transparent++;
          if (alpha >= 250) opaque++;
        }
        rendered.dispose();
        picture.dispose();
        source.dispose();
        codec.dispose();

        expect(transparent, greaterThan(size * size * 0.25), reason: 'Tint must leave the logo background transparent');
        expect(opaque, greaterThan(size * size * 0.1), reason: 'Tint must preserve the logo strokes');
      });
    }
  }
}

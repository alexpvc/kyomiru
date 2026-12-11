// Draws Kyomiru's PNG icons from lib/brand.dart.
// Run by hand after changing the logo:
//   flutter test tool/make_icons_test.dart
// Android 8+ uses the vector icon in res/mipmap-anydpi-v26; these PNGs are
// for older phones, plus a 512 px copy for GitHub in D:\AnimeApp\docs\brand.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anime_app/brand.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<List<int>> _icon(int px) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final s = px.toDouble();
  // Rounded square in graphite, like the adaptive icon on most launchers.
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Offset.zero & Size(s, s),
      Radius.circular(s * 0.22),
    ),
    Paint()..color = Brand.graphite,
  );
  // The K at the same size as in the adaptive icon (0.72 of 108 -> 66.7%).
  final k = s * 0.667;
  canvas.translate(
    s / 2 - Brand.center.dx * k / 100,
    s / 2 - Brand.center.dy * k / 100,
  );
  const MarkPainter().paint(canvas, Size(k, k));
  final image = await recorder.endRecording().toImage(px, px);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// The wide banner for the GitHub page: the K, the name and a tagline.
Future<List<int>> _banner(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Offset.zero & Size(w.toDouble(), h.toDouble()),
    Paint()..color = Brand.graphite,
  );
  final k = h * 0.42;
  final name = TextPainter(
    text: TextSpan(
      text: 'kyomiru',
      style: TextStyle(
        fontFamily: 'Unbounded',
        fontWeight: FontWeight.w600,
        fontSize: h * 0.16,
        color: Brand.bone,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final line = TextPainter(
    text: TextSpan(
      text: 'Anime and manga, from your own sources',
      style: TextStyle(
        fontFamily: 'Roboto',
        fontSize: h * 0.045,
        color: const Color(0xFF8C8880),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final gap = h * 0.06;
  final textW = name.width > line.width ? name.width : line.width;
  final left = (w - (k + gap + textW)) / 2;
  canvas.save();
  canvas.translate(left, (h - k) / 2);
  const MarkPainter().paint(canvas, Size(k, k));
  canvas.restore();
  final top = h / 2 - (name.height + h * 0.05 + line.height) / 2;
  name.paint(canvas, Offset(left + k + gap, top));
  line.paint(
    canvas,
    Offset(left + k + gap + h * 0.008, top + name.height + h * 0.05),
  );
  final image = await recorder.endRecording().toImage(w, h);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

Future<void> _font(String family, String path) async {
  final data = File(path).readAsBytesSync();
  await (FontLoader(
    family,
  )..addFont(Future.value(ByteData.sublistView(data)))).load();
}

void main() {
  testWidgets('make icons', (tester) async {
    await tester.runAsync(() async {
      const sizes = {
        'mdpi': 48,
        'hdpi': 72,
        'xhdpi': 96,
        'xxhdpi': 144,
        'xxxhdpi': 192,
      };
      for (final e in sizes.entries) {
        File('android/app/src/main/res/mipmap-${e.key}/ic_launcher.png')
            .writeAsBytesSync(await _icon(e.value));
      }
      final brand = Directory('../docs/brand')..createSync(recursive: true);
      File('${brand.path}/kyomiru-icon-512.png')
          .writeAsBytesSync(await _icon(512));
      File('web/favicon.png').writeAsBytesSync(await _icon(32));
      await _font('Unbounded', 'assets/fonts/Unbounded-SemiBold.ttf');
      await _font('Roboto', 'assets/fonts/roboto-regular.ttf');
      final assets = Directory('../.github/assets')
        ..createSync(recursive: true);
      File('${assets.path}/banner.png')
          .writeAsBytesSync(await _banner(1280, 640));
      File('${assets.path}/icon.png').writeAsBytesSync(await _icon(256));
    });
  });
}

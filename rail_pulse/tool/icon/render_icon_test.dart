// Draws the app icon: the same logo as the website (img/logo.svg), one green
// tile with a white train.
//
// Run:  flutter test tool/icon/render_icon_test.dart
// Then: python tool/icon/make_launcher_icons.py
//
// Writes 1024 px PNGs to tool/icon/out/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/app.dart';

const _size = 1024.0;

Future<void> _loadIconFont() async {
  // flutter_test does not load real fonts; read Material Icons from the SDK.
  final flutterRoot = File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final candidates = [
    '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    'D:/Project 2077/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  ];
  final file = candidates.map(File.new).firstWhere((f) => f.existsSync());
  final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  await loader.load();
}

/// [background]: paint the green. [train]: size of the white train as part
/// of the icon (0 = none). [corner]: rounding of the whole icon (0 = square,
/// for adaptive layers).
Future<void> _render(String name, {required bool background, double train = .6, double corner = 0}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const rect = Rect.fromLTWH(0, 0, _size, _size);

  if (corner > 0) {
    canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(_size * corner)));
  }
  if (background) canvas.drawRect(rect, Paint()..color = logoGreen);
  if (train > 0) {
    // As in the website's img/logo.svg: the train is 60 % of the tile.
    final glyph = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.train.codePoint),
        style: TextStyle(fontFamily: 'MaterialIcons', fontSize: _size * train, color: Colors.white, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    glyph.paint(canvas, rect.center - Offset(glyph.width / 2, glyph.height / 2));
  }

  final image = await recorder.endRecording().toImage(_size.toInt(), _size.toInt());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final out = File('tool/icon/out/$name.png')..createSync(recursive: true);
  out.writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  testWidgets('render app icon', (tester) async {
    await tester.runAsync(() async {
      await _loadIconFont();
      // Play Store / full-bleed square (stores apply their own mask).
      await _render('icon_square', background: true);
      // Older Android launchers: rounded square with transparent corners.
      await _render('icon_legacy', background: true, corner: .25);
      // Android 8+ adaptive icon: separate layers; keep the tile in the safe zone.
      await _render('adaptive_background', background: true, train: 0);
      await _render('adaptive_foreground', background: false, train: .4);
    });
  });
}

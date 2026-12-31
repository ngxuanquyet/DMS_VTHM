import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';

/// Dựng hình Tết (Lottie [_src], mặc định cành đào) thành các khung PNG để ghép ảnh động WebP — chạy qua `render.sh`.
const _out = String.fromEnvironment('OUT');
const _src = String.fromEnvironment('SRC', defaultValue: 'ani_lunar.json');
const _size = int.fromEnvironment('SIZE', defaultValue: 450); // 150 dp × 3
const _frames = int.fromEnvironment('FRAMES', defaultValue: 60); // vòng 3 giây × 20 khung/giây

void main() {
  testWidgets('dựng khung', (tester) async {
    await tester.runAsync(() async {
      final drawable = LottieDrawable(await LottieComposition.fromBytes(File('tool/festive/$_src').readAsBytesSync()));
      for (var i = 0; i < _frames; i++) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..clipRect(Rect.fromLTWH(0, 0, _size.toDouble(), _size.toDouble()));
        drawable
          ..setProgress(i / _frames)
          ..draw(canvas, Rect.fromLTWH(0, 0, _size.toDouble(), _size.toDouble()));
        final image = await recorder.endRecording().toImage(_size, _size);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_out/${i.toString().padLeft(3, '0')}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  });
}

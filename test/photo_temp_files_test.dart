import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vthm_dms/core/utils/image_upload_helper.dart';
import 'package:vthm_dms/core/utils/offline_photo_store.dart';
import 'package:vthm_dms/core/utils/photo_temp_files.dart';
import 'package:vthm_dms/core/utils/photo_watermark_helper.dart';

/// #24407 — ảnh trung gian (bản gắn watermark, bản nén) ghi vào thư mục làm việc riêng và được xoá ngay tại luồng tạo ra.
Future<File> _png(Directory dir, String name, {int width = 2400, int height = 1800}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()));
  canvas.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Paint()..color = const Color(0xFF2E7D32));
  for (var i = 0; i < 60; i++) {
    canvas.drawLine(Offset(i * 40.0, 0), Offset(0, i * 40.0), Paint()
      ..color = Colors.white
      ..strokeWidth = 3);
  }
  final pic = recorder.endRecording();
  final img = await pic.toImage(width, height);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  final f = File(p.join(dir.path, '$name.png'));
  await f.writeAsBytes(bytes!.buffer.asUint8List());
  return f;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory srcDir;
  late Directory work;

  setUp(() {
    root = Directory.systemTemp.createTempSync('photo_tmp_');
    srcDir = Directory(p.join(root.path, 'offline_visit_photos'))..createSync();
    PhotoTempFiles.debugRoot = root;
    work = Directory(p.join(root.path, PhotoTempFiles.dirName));
  });

  tearDown(() {
    PhotoTempFiles.debugRoot = null;
    root.deleteSync(recursive: true);
  });

  List<String> namesIn(Directory d) =>
      d.existsSync() ? (d.listSync().whereType<File>().map((f) => p.basename(f.path)).toList()..sort()) : <String>[];

  test('addWatermark ghi bản wm_ vào thư mục làm việc, không cạnh ảnh nguồn', () async {
    final src = await _png(srcDir, 'raw', width: 800, height: 600);
    final wm = await PhotoWatermarkHelper.addWatermark(imageFile: src, staffName: 'NV');
    expect(wm.path, isNot(src.path));
    expect(p.dirname(wm.path), work.path);
    expect(p.basename(wm.path), startsWith('wm_'));
    expect(namesIn(srcDir), ['raw.png'], reason: 'thư mục nguồn chỉ còn đúng ảnh nguồn');
  });

  test('prepareImageForUpload: bản trung gian bị bỏ, chỉ còn bản cuối; discardPrepared dọn nốt, ảnh nguồn còn nguyên',
      () async {
    final src = await _png(srcDir, 'visit_photo_1');
    final prepared = await ImageUploadHelper.prepareImageForUpload(src, staffName: 'NV');

    expect(PhotoWatermarkHelper.isWatermarked(prepared), isTrue);
    expect(p.dirname(prepared.path), work.path);
    // PNG chưa watermark ⇒ wm_*.jpg rồi (nếu nén ra tệp mới) wm_compressed_*.jpg — chỉ được còn MỘT tệp.
    expect(namesIn(work), [p.basename(prepared.path)]);
    expect(namesIn(srcDir), ['visit_photo_1.png']);

    await ImageUploadHelper.discardPrepared(source: src, prepared: prepared);
    expect(namesIn(work), isEmpty);
    expect(src.existsSync(), isTrue, reason: 'ảnh nguồn (mục hàng đợi còn trỏ tới) không bao giờ bị xoá ở bước gửi');
  });

  test('discardPrepared không xoá khi bản chuẩn bị chính là ảnh nguồn', () async {
    final src = await _png(srcDir, 'wm_ready', width: 400, height: 300);
    await ImageUploadHelper.discardPrepared(source: src, prepared: src);
    expect(src.existsSync(), isTrue);
  });

  test('copyStamped: bản chép mang mốc sửa HIỆN TẠI dù bản gốc cũ; nội dung giữ nguyên', () async {
    final f = await _png(srcDir, 'old', width: 10, height: 10);
    await f.setLastModified(DateTime.now().subtract(const Duration(days: 30)));
    final copy = await OfflinePhotoStore.copyStamped(f, p.join(srcDir.path, 'copy.png'));
    expect(await copy.readAsBytes(), await f.readAsBytes());
    expect(DateTime.now().difference(await copy.lastModified()).inMinutes, lessThan(1));
  });

  test('deleteUnlessSame / delete: xoá đúng tệp, tệp đã mất không ném', () async {
    final a = await _png(srcDir, 'a', width: 10, height: 10);
    final b = await _png(srcDir, 'b', width: 10, height: 10);
    await PhotoTempFiles.deleteUnlessSame(a, b);
    expect(a.existsSync(), isFalse);
    expect(b.existsSync(), isTrue);
    await PhotoTempFiles.delete(b);
    await PhotoTempFiles.delete(b); // tệp đã mất: không ném
    expect(b.existsSync(), isFalse);
  });
}

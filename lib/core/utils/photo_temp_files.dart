import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Ảnh TRUNG GIAN của app (#24407): bản gắn watermark `wm_*`, bản nén — ghi vào một thư mục RIÊNG trong thư mục tạm của
/// app thay vì cạnh ảnh nguồn (trước đây bản nén lúc gửi rơi vào chính thư mục ảnh offline, không ai xoá).
///
/// Luật dọn: luồng nào tạo ra bản trung gian thì xoá nó ngay khi xong việc ([deleteUnlessSame]) — ảnh gốc máy ảnh sau khi
/// đã gắn watermark, bản tạm sau khi đã chép vào thư mục lưu lâu dài, bản chuẩn bị gửi sau khi gửi. Lượt quét
/// [LocalHistoryRetention.sweepPhotoFiles] là lưới an toàn cho phần còn lại: app bị tắt giữa chừng, ảnh người dùng bỏ trên
/// màn (chụp lại, gỡ ảnh, huỷ giữa chừng), bản gốc cỡ lớn image_picker Android chép vào `cache/<uuid>/` (app không biết
/// đường dẫn).
class PhotoTempFiles {
  PhotoTempFiles._();

  static const dirName = 'dms_photo_work';

  /// Test đặt thư mục gốc thay cho `getTemporaryDirectory()` (không có kênh nền tảng trong `flutter test`).
  @visibleForTesting
  static Directory? debugRoot;

  /// Thư mục làm việc `<tạm của app>/dms_photo_work`; không lấy được (môi trường không có kênh nền tảng) ⇒ [fallback]
  /// (thư mục của ảnh nguồn — đúng hành vi cũ).
  static Future<Directory> workDir({required Directory fallback}) async {
    try {
      final root = debugRoot ?? await getTemporaryDirectory();
      final dir = Directory(p.join(root.path, dirName));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return fallback;
    }
  }

  static int _seq = 0;

  /// Tệp MỚI (chưa tạo) trong [workDir]: `<prefix><micro giây>_<số đếm><ext>` — nhiều ảnh cùng ghi một thư mục (chọn
  /// nhiều từ thư viện) không đè nhau. [prefix] mang dấu `wm_` ([PhotoWatermarkHelper.isWatermarked] nhận theo TÊN).
  static Future<File> newFile(String prefix, String ext, {required Directory fallback}) async {
    final dir = await workDir(fallback: fallback);
    return File(p.join(dir.path, '$prefix${DateTime.now().microsecondsSinceEpoch}_${_seq++}$ext'));
  }

  /// Ghi [bytes] vào tệp mới [file]; ghi hỏng giữa chừng (đầy bộ nhớ) ⇒ xoá bản dở rồi ném lại — mỗi cách ghi dự phòng
  /// dùng tên riêng ([newFile]), không xoá là để lại tệp cụt đúng lúc máy đang thiếu chỗ.
  static Future<File> write(File file, List<int> bytes) async {
    try {
      return await file.writeAsBytes(bytes);
    } catch (_) {
      await delete(file);
      rethrow;
    }
  }

  /// Xoá [victim] khi nó KHÁC tệp [keep] (bước xử lý trả về chính ảnh nguồn khi không làm gì / lỗi — khi đó không được
  /// xoá). Lỗi xoá bỏ qua: tệp còn sót thì lượt quét dọn sau.
  static Future<void> deleteUnlessSame(File victim, File keep) async {
    if (!p.equals(victim.path, keep.path)) await delete(victim);
  }

  /// Xoá tệp tạm [file] (ảnh người dùng chọn mà app không dùng tới). Lỗi bỏ qua — lượt quét dọn sau.
  static Future<void> delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[PhotoTempFiles] Không xoá được ${file.path}: $e');
    }
  }
}

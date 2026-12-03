import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../errors/app_exceptions.dart';
import 'photo_watermark_helper.dart';

/// Mã lỗi khi không chép được ảnh vào thư mục lưu lâu dài ([OfflinePhotoStore.persist] với `throwOnError`).
const String photoStoreFailedCode = 'PHOTO_STORE_FAILED';

/// Chép ảnh chờ gửi vào thư mục lưu lâu dài trong Documents của app (#24698).
///
/// Ảnh chụp nằm ở thư mục tạm / cache của camera (image_picker): hệ điều hành dọn trước khi có mạng là mục hàng đợi
/// chết vì "mất tệp". Gọi TRƯỚC khi xếp hàng. Dọn: theo dòng hàng đợi đã gửi (AppDatabase dọn tệp trong payload) + quét
/// mồ côi (LocalHistoryRetention — thêm [dirName] vào danh sách thư mục của nó).
class OfflinePhotoStore {
  OfflinePhotoStore._();

  /// Chuẩn hoá `file://…` ⇒ đường dẫn tệp.
  static String toFilePath(String raw) {
    if (!raw.startsWith('file://')) return raw;
    try {
      return Uri.parse(raw).toFilePath();
    } catch (_) {
      return raw.replaceFirst('file://', '');
    }
  }

  /// Tệp ảnh của mục hàng đợi còn trên máy không: đường dẫn đã lưu, hoặc — iOS đổi UUID thư mục app sau cập nhật/khôi phục —
  /// dựng lại theo thư mục Documents hiện tại. null = mất thật (#24698: trước đây chỉ ảnh điểm bán dựng lại, ảnh viếng
  /// thăm / phiếu / chấm công thành "mất tệp" dù tệp vẫn còn).
  static Future<File?> existingFile(String? path) async {
    if (path == null || path.isEmpty) return null;
    final clean = toFilePath(path);
    final file = File(clean);
    if (await file.exists()) return file;
    return rebaseToCurrentDocuments(clean);
  }

  /// Đường dẫn cũ `…/Documents/<phần sau>` dựng lại theo thư mục Documents HIỆN TẠI (null nếu không áp dụng / không có).
  static Future<File?> rebaseToCurrentDocuments(String path) async {
    const marker = '/Documents/';
    final i = path.indexOf(marker);
    if (i < 0) return null;
    try {
      final docs = (await getApplicationDocumentsDirectory()).path;
      final candidate = File(p.join(docs, path.substring(i + marker.length)));
      return candidate.path != path && await candidate.exists() ? candidate : null;
    } catch (_) {
      return null;
    }
  }

  /// Chép [src] sang [destPath] với mốc sửa BÂY GIỜ (#24407). `File.copy` trên iOS giữ mốc sửa của bản gốc ⇒ bản chép
  /// từ ảnh cũ (chọn từ thư viện, nháp lâu ngày) trông "quá hạn" với lượt quét [LocalHistoryRetention.sweepPhotoFiles] và
  /// có thể bị xoá trước khi bản ghi trỏ tới nó kịp lưu. Đặt mốc cho bản NGUỒN trước khi chép ⇒ bản chép sinh ra đã mang
  /// mốc mới, không có khe giữa "chép" và "đặt mốc" — CHỈ iOS (Android `File.copy` đã cho mốc mới; đặt mốc nguồn là kéo
  /// dài tuổi tệp mồ côi); đặt thêm cho bản chép. Giữ `File.copy`
  /// (không chép theo luồng): iOS sao bằng clone APFS — tức thì, không tốn thêm chỗ. Lỗi chép ném như `File.copy`.
  static Future<File> copyStamped(File src, String destPath) async {
    if (Platform.isIOS) await _stampNow(src);
    final copied = await src.copy(destPath);
    await _stampNow(copied);
    return copied;
  }

  static Future<void> _stampNow(File f) async {
    try {
      await f.setLastModified(DateTime.now());
    } catch (e) {
      debugPrint('[OfflinePhotoStore] Không đặt được mốc sửa ${f.path}: $e');
    }
  }

  /// Như [persist] cho MỘT ảnh, nhớ bản chép trong [memo] (ảnh gốc → bản chép): form lưu lại sau lỗi không chép thêm bản
  /// mới; chép hỏng (trả nguyên) không nhớ để lần sau thử lại.
  static int _dem = 0;

  static Future<String> persistOnce(Map<String, String> memo, String path,
      {required String dirName, required String prefix, bool throwOnError = false}) async {
    final daChep = memo[path];
    if (daChep != null && File(daChep).existsSync()) return daChep;
    final out = (await persist([path], dirName: dirName, prefix: prefix, throwOnError: throwOnError)).first;
    if (out != path) memo[path] = out;
    return out;
  }

  /// Bản lưu lâu dài của từng ảnh trong [paths], cùng thứ tự: token ảnh (32 hex), tệp đã nằm trong [dirName], tệp không
  /// còn ⇒ giữ nguyên; tệp khác ⇒ chép vào `Documents/<dirName>/<prefix>_<mốc>_<i>.<ext>` (giữ dấu "đã đóng watermark"
  /// — [PhotoWatermarkHelper.keepMarkerName] — không thì lúc gửi bị đóng thêm lớp thứ hai). Lỗi ⇒ trả nguyên [paths];
  /// [throwOnError] ⇒ lỗi ĐỌC/GHI tệp (chép hỏng, tạo thư mục hỏng) ném [photoStoreFailedCode] (thường là đầy bộ nhớ): luồng LƯU người dùng bấm (điểm bán, phiếu, khai
  /// báo) báo ngay để giải phóng dung lượng — xếp hàng đường dẫn tạm thì hệ điều hành dọn ảnh, mục chết "mất ảnh" sau khi
  /// người dùng đã thấy "đã lưu" (#25875).
  static Future<List<String>> persist(List<String> paths,
      {required String dirName, required String prefix, bool throwOnError = false}) async {
    if (paths.isEmpty) return paths;
    try {
      final docs = (await getApplicationDocumentsDirectory()).path;
      final dir = Directory(p.join(docs, dirName));
      if (!await dir.exists()) await dir.create(recursive: true);
      // Mốc + số đếm trong phiên: nhiều lần gọi một ảnh ([persistOnce]) trùng mốc micro giây không được đè tệp của nhau.
      final stamp = '${DateTime.now().microsecondsSinceEpoch}${_dem++}';
      final out = <String>[];
      for (var i = 0; i < paths.length; i++) {
        final raw = paths[i];
        if (raw.length == 32 && !raw.contains('/') && !raw.contains(r'\')) {
          out.add(raw);
          continue;
        }
        final path = toFilePath(raw);
        if (p.isWithin(dir.path, path)) {
          out.add(path);
          continue;
        }
        final src = File(path);
        if (!await src.exists()) {
          out.add(raw);
          continue;
        }
        final ext = p.extension(path).isNotEmpty ? p.extension(path) : '.jpg';
        final name = PhotoWatermarkHelper.keepMarkerName(src, '${prefix}_${stamp}_$i$ext');
        try {
          out.add((await copyStamped(src, p.join(dir.path, name))).path);
        } on FileSystemException {
          // Tệp CÓ mà chép hỏng — thường là đầy bộ nhớ.
          if (throwOnError) rethrow;
          out.add(raw);
        }
      }
      return out;
    } on FileSystemException catch (e) {
      debugPrint('[OfflinePhotoStore] Không chép được ảnh vào $dirName: $e');
      if (throwOnError) {
        throw const AppException(
            'Không lưu được ảnh vào máy (có thể bộ nhớ đã đầy). Giải phóng dung lượng rồi lưu lại.', null, photoStoreFailedCode);
      }
      return [...paths];
    } catch (e) {
      // Không lấy được thư mục của app (kênh nền tảng lỗi — môi trường test…): giữ nguyên như trước.
      debugPrint('[OfflinePhotoStore] Không chép được ảnh vào $dirName: $e');
      return [...paths];
    }
  }
}

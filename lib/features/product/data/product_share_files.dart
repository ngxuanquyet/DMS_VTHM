import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Thư mục tạm chứa ảnh tải về để chia sẻ (tab «Sản phẩm», #26951): `<tmp>/product_share/<lượt>/`.
/// Mỗi lượt chia sẻ một thư mục con riêng — hai lượt liền nhau không xoá file của nhau khi bảng chia sẻ còn đang đọc.
class ProductShareFiles {
  ProductShareFiles._();

  static const String folderName = 'product_share';

  /// Thư mục con cũ hơn ngần này thì dọn (bảng chia sẻ / app nhận đã đọc xong từ lâu).
  static const Duration staleAfter = Duration(minutes: 10);

  static Future<Directory> _root() async => Directory(p.join((await getTemporaryDirectory()).path, folderName));

  /// Dọn thư mục con cũ rồi tạo thư mục con mới cho lượt chia sẻ này.
  static Future<Directory> newSessionDir() async {
    final root = await _root();
    if (await root.exists()) {
      final now = DateTime.now();
      await for (final e in root.list()) {
        try {
          if (now.difference((await e.stat()).modified) > staleAfter) await e.delete(recursive: true);
        } catch (_) {}
      }
    }
    final dir = Directory(p.join(root.path, DateTime.now().microsecondsSinceEpoch.toString()));
    await dir.create(recursive: true);
    return dir;
  }

  /// Xoá hết (đăng xuất — máy dùng chung không giữ ảnh của người trước).
  static Future<void> clearAll() async {
    try {
      final root = await _root();
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {}
  }
}

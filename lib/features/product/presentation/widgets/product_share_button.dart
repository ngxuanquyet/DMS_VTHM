import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/widgets/app_fullscreen_image_viewer.dart';
import '../../../../core/widgets/app_snackbar.dart';
import '../../data/product_share_files.dart';
import '../product_strings.dart';

/// Mã HTTP của link ảnh ký sẵn đã hết hạn / sai chữ ký. `/designlib/img/...` trả **404** (ImgController ném NotFound — đo
/// 14/12/2026); 401/403/410 cho các kiểu link ký khác. Ảnh đã bị XOÁ trên máy chủ cũng trả 404 ⇒ cùng câu nhắc «kéo xuống
/// để tải lại» — tải lại thì ảnh đó biến khỏi chi tiết, nên câu nhắc vẫn dẫn tới đúng trạng thái.
bool isExpiredImageLinkStatus(int? code) => code == 401 || code == 403 || code == 404 || code == 410;

/// Nút chia sẻ ảnh đang xem (Zalo, tin nhắn… qua bảng chia sẻ của hệ điều hành): tải ảnh về thư mục tạm rồi chia sẻ
/// FILE (chia sẻ link thì người nhận không mở được — link ký sẵn có hạn). Mỗi lượt một thư mục con ([ProductShareFiles]).
class ProductShareButton extends ConsumerStatefulWidget {
  /// URL đầy đủ (đã ghép base URL).
  final String? url;

  /// Tên file gợi ý (mã sản phẩm…) — chỉ giữ ký tự an toàn.
  final String fileBaseName;

  const ProductShareButton({super.key, required this.url, required this.fileBaseName});

  @override
  ConsumerState<ProductShareButton> createState() => _ProductShareButtonState();
}

class _ProductShareButtonState extends ConsumerState<ProductShareButton> {
  bool _busy = false;
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _share() async {
    final url = widget.url;
    if (url == null || _busy) return;
    final strings = ref.read(stringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final cancel = _cancel = CancelToken();
    setState(() => _busy = true);
    // Link ký sẵn, không cần header đăng nhập ⇒ Dio trần (không qua interceptor gắn token), có hạn chờ như API.
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: AppConstants.connectTimeout),
        receiveTimeout: const Duration(milliseconds: AppConstants.receiveTimeout),
      ),
    );
    try {
      final dir = await ProductShareFiles.newSessionDir();
      final safe = widget.fileBaseName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
      final base = safe.isEmpty ? 'anh' : safe;
      final tmp = p.join(dir.path, '$base.tmp');
      final res = await dio.download(url, tmp, cancelToken: cancel);
      if (!mounted) return;
      final header = (res.headers.value(Headers.contentTypeHeader) ?? '').split(';').first.trim();
      // Máy chủ trả kiểu lạ (octet-stream…) ⇒ vẫn khai là ảnh để Zalo / tin nhắn nhận như ảnh.
      final type = header.startsWith('image/') ? header : 'image/jpeg';
      final ext = type.contains('png') ? 'png' : (type.contains('webp') ? 'webp' : 'jpg');
      final file = await File(tmp).rename(p.join(dir.path, '$base.$ext'));
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: type)],
          sharePositionOrigin: origin,
        ),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return;
      final code = e.response?.statusCode;
      if (isExpiredImageLinkStatus(code)) {
        // Link ký sẵn đã hết hạn — chỉ báo; người dùng đóng ảnh, kéo xuống để lấy link mới (không tự tải lại / tự đóng).
        AppSnackBar.showWarningOn(messenger, strings.productShareLinkExpired);
      } else {
        AppSnackBar.showWarningOn(messenger, strings.productShareFailed);
      }
    } catch (_) {
      AppSnackBar.showWarningOn(messenger, strings.productShareFailed);
    } finally {
      dio.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    if (widget.url == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: strings.productShare,
      onPressed: _busy ? null : _share,
      icon: _busy
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.share_rounded, color: Colors.white, size: 24),
    );
  }
}

/// Mở trình xem ảnh toàn màn (vuốt giữa các ảnh, phóng to) kèm nút chia sẻ ảnh đang xem.
Future<void> openProductImageViewer(
  BuildContext context, {
  required List<FullScreenImageItem> items,
  int initialIndex = 0,
  required String shareBaseName,
}) {
  return AppFullScreenImageViewer.open(
    context,
    items: items,
    initialIndex: initialIndex,
    actionsBuilder: (ctx, item) =>
        ProductShareButton(key: ValueKey(item.url), url: item.resolvedUrl, fileBaseName: shareBaseName),
  );
}

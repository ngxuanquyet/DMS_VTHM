import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_fullscreen_image_viewer.dart';

/// Đường ảnh tương đối gốc API (`/designlib/img/...`) ⇒ ghép base URL — cùng quy tắc trình xem ảnh toàn màn.
String? productImageUrl(String? raw) => FullScreenImageItem(url: raw).resolvedUrl;

/// Tên màu trạng thái máy chủ trả (`lifecycle_color`) — bộ tên Bootstrap (`success`, `danger`,
/// `warning`, `info`, `primary`, `secondary`, `dark`, `default`); nhận thêm tên antd / mã `#RRGGBB` cho chắc. Lạ ⇒ xám.
Color statusColor(String? name) {
  final n = (name ?? '').trim().toLowerCase();
  if (n.startsWith('#') && (n.length == 7 || n.length == 9)) {
    final v = int.tryParse(n.substring(1), radix: 16);
    if (v != null) return Color(n.length == 7 ? 0xFF000000 | v : v);
  }
  return switch (n) {
    'success' || 'green' => const Color(0xFF198754),
    'danger' || 'error' || 'red' => const Color(0xFFDC3545),
    'warning' || 'gold' || 'orange' => const Color(0xFFD48806),
    'info' || 'cyan' => const Color(0xFF0AA2C0),
    'primary' || 'blue' || 'processing' => const Color(0xFF0D6EFD),
    'dark' => const Color(0xFF343A40),
    'purple' => const Color(0xFF6F42C1),
    _ => const Color(0xFF8C8C8C), // secondary / default / lạ
  };
}

/// «2026-12-10 09:12:00» / «2026-12-07 16:23:17+07» ⇒ «10/12/2026 09:12» theo giờ máy; chỉ ngày ⇒ «01/03/2025».
/// Không đọc được ⇒ giữ nguyên.
String productFormatDate(String? raw, {bool withTime = true}) {
  if (raw == null || raw.isEmpty) return '';
  // Có múi giờ (+07) thì Dart trả giờ UTC ⇒ đổi về giờ máy; không có múi giờ thì đã là giờ máy.
  final d = DateTime.tryParse(raw)?.toLocal();
  if (d == null) return raw;
  final hasTime = withTime && raw.length > 10;
  return DateFormat(hasTime ? 'dd/MM/yyyy HH:mm' : 'dd/MM/yyyy').format(d);
}

/// Nhãn màu kiểu Tag (nền nhạt, viền + chữ cùng màu).
class ProductTag extends StatelessWidget {
  final String label;
  final String? color;
  final Color? fixedColor;

  const ProductTag({super.key, required this.label, this.color, this.fixedColor});

  @override
  Widget build(BuildContext context) {
    final c = fixedColor ?? statusColor(color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w600, height: 1.2),
      ),
    );
  }
}

/// Ảnh mạng có ô xám thay thế (thiếu ảnh / lỗi tải / đang tải). Bộ đệm: ImageCache sẵn có của Flutter.
class ProductImage extends StatelessWidget {
  final String? url;
  final BoxFit fit;
  final int? cacheWidth;
  final double iconSize;
  final Widget? placeholderChild;

  /// true (ảnh của ĐÚNG một tài sản — nơi gọi đặt `key: ValueKey(asset.id)`): giữ ảnh cũ tới khi ảnh mới có khung hình,
  /// kéo-tải-lại đổi link ký không chớp xám. Ô đang hiện icon ảnh hỏng (link hết hạn) thì giữ icon tới khi ảnh mới có khung
  /// hình đầu (giới hạn của `gaplessPlayback` — chấp nhận). false (ô bị tái dùng cho dữ liệu khác: lưới / dòng danh sách,
  /// ảnh trưng bày, phối bộ): khoá theo URL — không hiện ảnh của dòng trước.
  final bool gapless;

  const ProductImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.iconSize = 28,
    this.placeholderChild,
    this.gapless = false,
  });

  @override
  Widget build(BuildContext context) {
    final resolved = productImageUrl(url);
    if (resolved == null) return _placeholder(context);
    return Image.network(
      resolved,
      key: gapless ? null : ValueKey(resolved),
      gaplessPlayback: gapless,
      fit: fit,
      cacheWidth: cacheWidth,
      // Chưa có khung hình ⇒ ô xám nằm dưới ảnh (không trắng trống).
      frameBuilder: (ctx, child, frame, sync) => frame == null && !sync
          ? Stack(fit: StackFit.expand, children: [_placeholder(ctx, loading: true), child])
          : child,
      // Lỗi tải (vd link ký sẵn đã hết hạn) ⇒ ô xám + icon nhỏ; kéo để tải lại lấy link mới.
      errorBuilder: (ctx, _, __) => _placeholder(ctx, broken: true),
    );
  }

  Widget _placeholder(BuildContext context, {bool loading = false, bool broken = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark ? AppColors.darkOnSurfaceVariant : const Color(0xFF9CA3AF);
    return Container(
      color: isDark ? AppColors.darkSurfaceContainer : const Color(0xFFE5E7EB),
      alignment: Alignment.center,
      child: loading
          ? null
          : broken
              ? Icon(Icons.broken_image_outlined, size: (iconSize * 0.7).clamp(14, 28).toDouble(), color: iconColor)
              : placeholderChild ?? Icon(Icons.grid_view_rounded, size: iconSize, color: iconColor),
    );
  }
}

/// Huy hiệu «360°» trên ô ảnh panorama ([ProductAsset.isPanorama]).
class ProductPanoramaBadge extends StatelessWidget {
  final double fontSize;

  const ProductPanoramaBadge({super.key, this.fontSize = 11});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.threesixty_rounded, size: fontSize + 3, color: Colors.white),
          const SizedBox(width: 3),
          Text('360°', style: TextStyle(color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// Dòng cuối danh sách cuộn vô hạn: đang tải thêm / lỗi tải thêm (chạm thử lại).
class ProductLoadMoreFooter extends StatelessWidget {
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;

  const ProductLoadMoreFooter({super.key, required this.loading, this.errorText, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))),
      );
    }
    if (errorText == null) return const SizedBox.shrink();
    return InkWell(
      onTap: onRetry,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(errorText!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.warning)),
      ),
    );
  }
}

/// Gọi [onLoadMore] khi cuộn gần đáy (cách đáy < 600px).
bool productNearEndHandler(ScrollNotification n, VoidCallback onLoadMore) {
  if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600) onLoadMore();
  return false;
}

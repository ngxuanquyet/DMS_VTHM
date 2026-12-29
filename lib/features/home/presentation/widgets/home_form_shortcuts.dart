import 'package:flutter/material.dart';

import '../../../forms/domain/entities/market_form_entity.dart';

/// Biểu tượng của lối tắt theo mã máy chủ gửi (`home_icon`, enum `FormHomeIcon` phía server). Mã lạ (server mới hơn app) ⇒
/// biểu tượng tờ khai.
const _icons = <String, IconData>{
  'clipboard': Icons.assignment_rounded,
  'lightbulb': Icons.lightbulb_rounded,
  'camera': Icons.photo_camera_rounded,
  'price': Icons.sell_rounded,
  'chart': Icons.bar_chart_rounded,
  'gift': Icons.card_giftcard_rounded,
  'star': Icons.star_rounded,
  'comment': Icons.chat_rounded,
  'truck': Icons.local_shipping_rounded,
  'flag': Icons.flag_rounded,
};

/// Biểu mẫu được đưa lên Trang chủ, theo thứ tự máy chủ trả, tối đa [max] ô.
List<MarketFormConfigEntity> homeShortcutForms(List<MarketFormConfigEntity> forms, int max) =>
    forms.where((f) => f.isCollect && f.homeShortcut).take(max).toList();

/// Lối tắt biểu mẫu dưới các nút chính của Trang chủ (#27819) — danh sách cấu hình ở server, thêm bớt không cần ra bản app mới.
/// Hai ô một hàng; ô lẻ cuối trải hết hàng. Ô thấp hơn nút chính để Chấm công / Viếng thăm vẫn nổi nhất.
class HomeFormShortcuts extends StatelessWidget {
  final List<MarketFormConfigEntity> forms;
  final ValueChanged<MarketFormConfigEntity> onOpen;

  /// `configId` của ô đang mở (tải lại danh sách) — ô đó hiện vòng quay.
  final int? openingId;

  const HomeFormShortcuts({super.key, required this.forms, required this.onOpen, this.openingId});

  @override
  Widget build(BuildContext context) {
    Widget tile(MarketFormConfigEntity f, {bool wide = false}) => _ShortcutTile(
      key: ValueKey('home_form_${f.configId}'),
      form: f,
      wide: wide,
      loading: f.configId == openingId,
      onTap: () => onOpen(f),
    );

    // Ô cao cố định, tên tối đa hai dòng: chữ hệ thống phóng quá 1.3 thì dòng hai bị xén.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < forms.length; i += 2)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Row(
                children: [
                  Expanded(child: tile(forms[i], wide: i + 1 == forms.length)),
                  if (i + 1 < forms.length) ...[const SizedBox(width: 14), Expanded(child: tile(forms[i + 1]))],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  final MarketFormConfigEntity form;

  /// Ô trải hết hàng — mới đủ chỗ cho mũi tên, ô nửa hàng nhường chỗ cho tên.
  final bool wide;
  final bool loading;
  final VoidCallback onTap;

  const _ShortcutTile({super.key, required this.form, required this.wide, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const color = Color(0xFFE11D48);

    return Material(
      color: isDark ? color.withValues(alpha: 0.16) : const Color(0xFFFFE4E6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: isDark ? color.withValues(alpha: 0.32) : const Color(0xFFFECDD3), width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                if (loading)
                  const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, color: color))
                else
                  Icon(_icons[form.homeIcon] ?? _icons['clipboard'], color: color, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    form.homeTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: color, fontSize: 15, height: 1.2, fontWeight: FontWeight.w700),
                  ),
                ),
                if (wide) const Icon(Icons.chevron_right_rounded, color: color, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

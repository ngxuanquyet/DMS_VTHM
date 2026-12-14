import 'package:flutter/material.dart';

import '../../../../core/localization/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../domain/entities/product_entities.dart';
import '../product_strings.dart';
import 'product_common.dart';

/// Nhãn trạng thái vòng đời + «Mới».
class ProductStatusTags extends StatelessWidget {
  final String? lifecycleLabel;
  final String? lifecycleColor;
  final bool isNew;
  final AppStrings strings;

  /// Một hàng, nhãn dài cắt «…» (thẻ lưới — chiều cao thẻ tính sẵn, không được xuống dòng).
  final bool singleLine;

  const ProductStatusTags({
    super.key,
    required this.lifecycleLabel,
    required this.lifecycleColor,
    required this.isNew,
    required this.strings,
    this.singleLine = false,
  });

  @override
  Widget build(BuildContext context) {
    if (lifecycleLabel == null && !isNew) return const SizedBox.shrink();
    if (singleLine) {
      return Row(
        children: [
          if (lifecycleLabel != null)
            Flexible(
              child: ProductTag(label: lifecycleLabel!, color: lifecycleColor),
            ),
          if (lifecycleLabel != null && isNew) const SizedBox(width: 4),
          if (isNew) ProductTag(label: strings.productNew, fixedColor: const Color(0xFFC41D7F)),
        ],
      );
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        if (lifecycleLabel != null) ProductTag(label: lifecycleLabel!, color: lifecycleColor),
        if (isNew) ProductTag(label: strings.productNew, fixedColor: const Color(0xFFC41D7F)),
      ],
    );
  }
}

class _CardShell extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;

  const _CardShell({required this.child, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest,
      borderRadius: AppRadius.roundedLg,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedLg,
            border: Border.all(
              color: isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Thẻ lưới 2 cột. Chiều cao ô lưới = ảnh vuông + [gridTextExtent] (theo cỡ chữ máy) — sửa bố cục chữ dưới đây thì sửa
/// cả hàm đó.
///
/// Cộng TỪNG dòng theo cỡ chữ riêng của nó (TextScaler của Android 14+ phi tuyến — chữ nhỏ phóng nhiều hơn chữ lớn, không
/// scale một tổng được): mã labelLarge 14 × 20/14, hãng·cỡ + men bodySmall 12 × 16/12, nhãn 11 × 1.2 + đệm 2+2 + viền 1+1
/// ([ProductTag]); đệm 6+6, cách 6, viền thẻ 1+1. Dư 4px cho sai số làm tròn.
double gridTextExtent(TextScaler scaler) {
  double line(double fontSize, double height) => scaler.scale(fontSize) * height;
  return line(14, 20 / 14) + line(12, 16 / 12) * 2 + (line(11, 1.2) + 4 + 2) + 6 + 6 + 6 + 2 + 4;
}

class ProductGridCard extends StatelessWidget {
  final ProductRow row;
  final AppStrings strings;
  final VoidCallback onTap;

  const ProductGridCard({super.key, required this.row, required this.strings, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    return _CardShell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(aspectRatio: 1, child: ProductImage(url: row.thumbUrl, cacheWidth: 400)),
          Expanded(
            // Cắt gọn nếu máy có phông lạ cao hơn dự tính — không vẽ vạch tràn.
            child: ClipRect(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Mã mẫu ngắn (25525) như lưới site sales — mã định danh đầy đủ quá dài cho nửa màn.
                    Text(
                      row.designCode ?? row.identifyCode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (row.brandSize.isNotEmpty)
                      Text(
                        row.brandSize,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySmall(color: muted),
                      ),
                    if (row.enamelName != null)
                      Text(
                        row.enamelName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySmall(color: muted),
                      ),
                    const SizedBox(height: 6),
                    ProductStatusTags(
                      lifecycleLabel: row.lifecycleLabel,
                      lifecycleColor: row.lifecycleColor,
                      isNew: row.isNew,
                      strings: strings,
                      singleLine: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dòng danh sách có ảnh nhỏ.
class ProductListTile extends StatelessWidget {
  final ProductRow row;
  final AppStrings strings;
  final VoidCallback onTap;

  const ProductListTile({super.key, required this.row, required this.strings, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    return _CardShell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: AppRadius.roundedMd,
              child: SizedBox(
                width: 72,
                height: 72,
                child: ProductImage(url: row.thumbUrl, cacheWidth: 216, iconSize: 22),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.identifyCode,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700),
                  ),
                  if (row.name != null)
                    Text(
                      row.name!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySmall(color: muted),
                    ),
                  if (row.sizeEnamel.isNotEmpty)
                    Text(
                      row.sizeEnamel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodySmall(color: muted),
                    ),
                  const SizedBox(height: 4),
                  ProductStatusTags(
                    lifecycleLabel: row.lifecycleLabel,
                    lifecycleColor: row.lifecycleColor,
                    isNew: row.isNew,
                    strings: strings,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: muted),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../rules/mobile_rules_service.dart';
import 'festive_blossom_loading.dart';

/// Reusable loading indicator powered by Lottie animation `loading.json`.
/// Ngày Tết (mobile-rules `festive`) thay bằng hoa mai / hoa đào sáng dần từng cánh ([FestiveBlossomLoading]).
/// Falls back to [CircularProgressIndicator] if the animation cannot be rendered.
class AppLoading extends StatelessWidget {
  final double? size;
  final double? width;
  final double? height;
  final BoxFit fit;

  /// Chỗ nhỏ (chân danh sách, trong thẻ): ngày thường dùng vòng xoay — `loading.json` có lề rộng, thu nhỏ là chấm li ti không thấy được.
  final bool spinner;

  const AppLoading({
    super.key,
    this.size,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.spinner = false,
  });

  @override
  Widget build(BuildContext context) {
    // Generous default size for prominent, clear visibility
    final effectiveWidth = size ?? width ?? 200.0;
    final effectiveHeight = size ?? height ?? 200.0;

    if (MobileRulesNotifier.isFestiveToday) {
      // Hình Lottie có lề trong khung; hoa thì không ⇒ khung lớn lấy bông vừa phải, khung nhỏ (trong nút, dòng chữ) lấy gần trọn.
      final box = effectiveWidth < effectiveHeight ? effectiveWidth : effectiveHeight;
      return SizedBox(
        width: effectiveWidth,
        height: effectiveHeight,
        child: Center(child: FestiveBlossomLoading(size: box > 100 ? box * 0.5 : box * 0.9)),
      );
    }

    if (spinner) {
      return SizedBox(width: effectiveWidth, height: effectiveHeight, child: const CircularProgressIndicator(strokeWidth: 2.5));
    }

    return SizedBox(
      width: effectiveWidth,
      height: effectiveHeight,
      child: Lottie.asset(
        'assets/animations/loading.json',
        width: effectiveWidth,
        height: effectiveHeight,
        fit: fit,
        errorBuilder: (context, error, stackTrace) {
          return Center(
            child: SizedBox(
              width: (effectiveWidth * 0.4).clamp(16.0, 56.0),
              height: (effectiveHeight * 0.4).clamp(16.0, 56.0),
              child: const CircularProgressIndicator(strokeWidth: 3),
            ),
          );
        },
      ),
    );
  }
}

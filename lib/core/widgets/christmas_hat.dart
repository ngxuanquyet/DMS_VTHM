import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../constants/app_assets.dart';

/// Đội mũ Noel (Lottie lắc lặp) lên góc trên-phải của [child] — logo splash và avatar top bar (chủ hệ thống chốt
/// theo ảnh minh hoạ 11/12/2026). Không chặn chạm, không đổi kích thước [child]; file hỏng/thiếu ⇒ không hiện gì.
class ChristmasHat extends StatelessWidget {
  final Widget child;

  /// Bề ngang hình mũ (phần có nét vẽ, không tính khoảng trống của khung Lottie).
  final double hatWidth;

  /// Điểm đặt góc trên-trái hình mũ, tính từ góc trên-trái của [child].
  final Offset anchor;

  const ChristmasHat({
    super.key,
    required this.child,
    required this.hatWidth,
    required this.anchor,
  });

  // Khung Lottie 280×280, hình mũ chỉ nằm ở x 140..276, y 12..112 (đo khung hình 11/12/2026).
  static const _frame = 280.0;
  static const _contentLeft = 140.0;
  static const _contentTop = 12.0;
  static const _contentWidth = 136.0;

  @override
  Widget build(BuildContext context) {
    final scale = hatWidth / _contentWidth;
    final box = _frame * scale;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          left: anchor.dx - _contentLeft * scale,
          top: anchor.dy - _contentTop * scale,
          width: box,
          height: box,
          child: IgnorePointer(
            child: Lottie.asset(
              AppAssets.christmasHat,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}

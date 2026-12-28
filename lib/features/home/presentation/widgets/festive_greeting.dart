import 'package:flutter/material.dart';

import '../../../../core/constants/app_assets.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/festive_animation.dart';

/// Lời chào ngày Tết: cành đào + đèn lồng ở góc trên bên phải trang chủ, sát mép màn hình, ngay dưới thanh tiêu đề.
///
/// Lời chào chừa hẳn bề ngang của hiệu ứng (tên dài tự xuống dòng) và khối này cao ít nhất tới đáy đèn lồng, nên thẻ chấm công
/// bên dưới không bị đè. Giả định nằm đầu vùng cuộn có lề `marginMobile` × `stackMd` của `HomeScreen`.
class FestiveGreeting extends StatelessWidget {
  final Widget child;

  const FestiveGreeting({super.key, required this.child});

  static const double _size = 150;

  /// Đáy tua đèn lồng ở 73% chiều cao khung hình; mép phải cành đào ở 97% chiều ngang.
  static const double _lanternBottom = _size * 0.73;
  static const double _rightGap = _size * 0.03;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Positioned(
          top: -AppSpacing.stackMd,
          right: -AppSpacing.marginMobile - _rightGap,
          child: FestiveAnimation(asset: AppAssets.lunarBranch, size: _size),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _lanternBottom - AppSpacing.stackLg),
          child: Padding(
            padding: const EdgeInsets.only(right: _size - AppSpacing.marginMobile),
            child: child,
          ),
        ),
      ],
    );
  }
}

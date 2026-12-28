import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

/// Hiệu ứng Tết hình vuông, chỉ để trang trí: không nhận chạm, trình đọc màn hình bỏ qua, hỏng file thì để trống.
class FestiveAnimation extends StatelessWidget {
  final String asset;
  final double size;

  const FestiveAnimation({super.key, required this.asset, required this.size});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          // Cắt theo khung: cánh hoa, đèn lồng lắc ra ngoài khung hình không được vẽ đè chỗ khác.
          child: ClipRect(
            child: Lottie.asset(
              asset,
              width: size,
              height: size,
              fit: BoxFit.contain,
              // Lặp suốt lúc màn mở: 30 khung/giây (file gốc 60) + giữ sẵn lệnh vẽ từng khung để nhẹ máy, đỡ pin.
              frameRate: const FrameRate(30),
              renderCache: RenderCache.drawingCommands,
              errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
            ),
          ),
        ),
      ),
    );
  }
}

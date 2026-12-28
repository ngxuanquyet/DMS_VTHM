import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

/// Hiệu ứng Tết hình vuông, chỉ để trang trí: không nhận chạm, trình đọc màn hình bỏ qua, hỏng file thì để trống.
///
/// [asset] là ảnh động dựng sẵn (`.webp`) hoặc Lottie (`.json`). Màn mở LÂU (trang chủ) dùng ảnh dựng sẵn: Lottie bắt GPU vẽ
/// lại mọi nét ở từng khung, làm giật khi cuộn (28/12/2026). Lottie chỉ cho màn hiện vài giây. Dựng lại ảnh: `tool/festive/render.sh`.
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
            child: asset.endsWith('.webp')
                ? Image.asset(
                    asset,
                    width: size,
                    height: size,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
                  )
                : Lottie.asset(
                    asset,
                    width: size,
                    height: size,
                    fit: BoxFit.contain,
                    // 30 khung/giây (file gốc 60) + giữ sẵn lệnh vẽ từng khung để nhẹ máy.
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

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../constants/app_assets.dart';

/// Lottie «Merry Christmas» phát MỘT lượt ngay TRÊN bottom bar mỗi lần QUAY LẠI tab Trang chủ (09/12/2026).
///
/// Lần đầu dựng khung (mở app vào Trang chủ) KHÔNG phát — lúc đó thanh đồng bộ tự động đang hiện (chủ hệ thống chốt).
///
/// Bọc thân khung 5 tab (`MainShellScaffold`, `extendBody: true` ⇒ `MediaQuery.padding.bottom` của thân = chiều cao bottom
/// bar): `active` chuyển `false` → `true` (từ tab khác quay lại Trang chủ) ⇒ phát lại từ đầu, hết lượt thì tự
/// gỡ khỏi cây; rời tab ⇒ tắt ngay. Không chặn chạm vào nội dung bên dưới; file hỏng/thiếu ⇒ không hiện gì.
class ChristmasOverlay extends StatefulWidget {
  final bool active;
  final Widget child;

  const ChristmasOverlay({super.key, required this.active, required this.child});

  /// Phần trên của khung Lottie được giữ lại (đo khung hình 09/12/2026: mặt đất ở ~39% chiều cao).
  static const visibleHeightFactor = 0.42;

  @override
  State<ChristmasOverlay> createState() => _ChristmasOverlayState();
}

class _ChristmasOverlayState extends State<ChristmasOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() => _playing = false);
    });
  bool _playing = false; // lần dựng đầu KHÔNG phát, kể cả khi đang ở Trang chủ

  @override
  void didUpdateWidget(ChristmasOverlay old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) {
      _controller.stop();
      _playing = widget.active; // vào lại Trang chủ ⇒ dựng lại Lottie, onLoaded phát từ đầu
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // LUÔN bọc Stack: đổi qua lại child trần ↔ Stack là đổi cha của khung tab ⇒ dựng lại cả 5 tab, mất trạng thái.
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_playing)
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.paddingOf(context).bottom,
            child: IgnorePointer(
              // Cảnh (xe tuần lộc + hàng thông) chỉ chiếm ~40% trên của khung 1125×647, dưới để trống ⇒ cắt phần trống để
              // mặt đất chạm sát mép trên bottom bar.
              child: ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: ChristmasOverlay.visibleHeightFactor,
                  child: Lottie.asset(
                    AppAssets.homeMerryChristmas,
                    controller: _controller,
                    fit: BoxFit.fitWidth,
                    onLoaded: (composition) {
                      _controller.duration = composition.duration;
                      _controller.forward(from: 0);
                    },
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

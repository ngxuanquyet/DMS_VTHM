import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../constants/app_assets.dart';
import '../rules/mobile_rules_service.dart';

/// Mặt nút tròn 56 của menu nổi (màn Khách hàng, màn Tuyến). Ngày Tết (mobile-rules `festive`): viền vàng, Thần Tài ló đầu phía
/// trên (mẫu D duyệt 31/12/2026), mở menu thì thụt xuống sau nút. Chỉ động một lượt 6 giây lúc mở màn và lúc đóng menu rồi
/// đứng yên — màn này mở lâu, chạy mãi thì tốn máy.
class MenuFabFace extends StatefulWidget {
  final bool isOpen;
  final Widget child;

  const MenuFabFace({super.key, required this.isOpen, required this.child});

  /// Phần Thần Tài nhô lên trên nút — thứ nằm ngay trên nút (nút lên đầu danh sách) phải dời lên chừng này.
  static double get headRoom => MobileRulesNotifier.isFestiveToday ? 36 : 0;

  @override
  State<MenuFabFace> createState() => _MenuFabFaceState();
}

class _MenuFabFaceState extends State<MenuFabFace> with SingleTickerProviderStateMixin {
  late final AnimationController _play;

  @override
  void initState() {
    super.initState();
    _play = AnimationController(vsync: this, duration: const Duration(seconds: 6));
    if (MobileRulesNotifier.isFestiveToday) _play.forward();
  }

  @override
  void didUpdateWidget(MenuFabFace old) {
    super.didUpdateWidget(old);
    if (old.isOpen && !widget.isOpen && MobileRulesNotifier.isFestiveToday) _play.forward(from: 0);
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final festive = MobileRulesNotifier.isFestiveToday;
    return SizedBox.square(
      dimension: 56,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (festive)
            Positioned(
              left: -18,
              top: -46,
              width: 92,
              height: 92,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: AnimatedOpacity(
                    opacity: widget.isOpen ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: AnimatedSlide(
                      offset: Offset(0, widget.isOpen ? 0.45 : 0),
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutBack,
                      child: Lottie.asset(
                        AppAssets.festiveFabHead,
                        controller: _play,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF10B981), // Emerald
                    Color(0xFF059669), // Dark Emerald
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF10B981).withValues(alpha: 0.45),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              foregroundDecoration: festive
                  ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0xFFFFD24A), width: 2))
                  : null,
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}

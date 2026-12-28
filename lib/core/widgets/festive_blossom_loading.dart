import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Hình chờ ngày Tết: bông hoa năm cánh sáng dần từng cánh (mockup 5B duyệt 28/12/2026) — hoa mai, hoặc hoa đào theo miền [peach]. Vẽ thẳng vài nét, không cần tệp ảnh.
class FestiveBlossomLoading extends StatefulWidget {
  /// Đường kính bông hoa.
  final double size;

  /// Người miền Bắc thấy hoa đào — `festiveBranchProvider` đặt cùng lúc chọn cành hoa trang chủ; chưa biết miền ⇒ hoa mai.
  static final ValueNotifier<bool> peach = ValueNotifier(false);

  /// `false` = hoa đứng yên, đủ năm cánh.
  final bool animate;

  const FestiveBlossomLoading({super.key, required this.size, this.animate = true});

  @override
  State<FestiveBlossomLoading> createState() => _FestiveBlossomLoadingState();
}

class _FestiveBlossomLoadingState extends State<FestiveBlossomLoading> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _turn.repeat();
  }

  @override
  void didUpdateWidget(FestiveBlossomLoading old) {
    super.didUpdateWidget(old);
    if (widget.animate == old.animate) return;
    widget.animate ? _turn.repeat() : _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(size: Size.square(widget.size), painter: _BlossomPainter(_turn, animate: widget.animate)));
}

class _BlossomPainter extends CustomPainter {
  final Animation<double> turn;
  final bool animate;

  _BlossomPainter(this.turn, {required this.animate}) : super(repaint: Listenable.merge([turn, FestiveBlossomLoading.peach]));

  /// Một cánh trong hệ toạ độ bông hoa bán kính 24.
  static final Path _petal = Path()
    ..moveTo(0, -3)
    ..cubicTo(-10, -9, -9, -22, 0, -23)
    ..cubicTo(9, -22, 10, -9, 0, -3)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final (petalColor, stamenColor) = FestiveBlossomLoading.peach.value
        ? (const Color(0xFFF78FB3), const Color(0xFFBE185D))
        : (const Color(0xFFFFC81E), const Color(0xFFC2410C));
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.shortestSide / 48);
    for (var k = 0; k < 5; k++) {
      // Cánh thứ k sáng nhất ở nhịp k/5 rồi mờ dần tới khi quay lại lượt.
      final age = animate ? (turn.value - k / 5) % 1.0 : 0.0;
      canvas
        ..save()
        ..rotate(k * 2 * math.pi / 5)
        ..drawPath(_petal, Paint()..color = petalColor.withValues(alpha: 1 - 0.78 * age))
        ..restore();
    }
    final line = Paint()
      ..color = stamenColor
      ..strokeWidth = 0.9;
    final dot = Paint()..color = stamenColor;
    for (var k = 0; k < 10; k++) {
      final tip = Offset.fromDirection(k * math.pi / 5 - math.pi / 2, 8.6);
      canvas
        ..drawLine(Offset.zero, tip, line)
        ..drawCircle(tip, 1.2, dot);
    }
  }

  @override
  bool shouldRepaint(_BlossomPainter old) => old.turn != turn || old.animate != animate;
}

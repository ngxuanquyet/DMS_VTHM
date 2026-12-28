import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Hình chờ ngày Tết: hoa mai năm cánh sáng dần từng cánh (mockup 5B duyệt 28/12/2026). Vẽ thẳng vài nét, không cần tệp ảnh.
class FestiveBlossomLoading extends StatefulWidget {
  /// Đường kính bông hoa.
  final double size;

  const FestiveBlossomLoading({super.key, required this.size});

  @override
  State<FestiveBlossomLoading> createState() => _FestiveBlossomLoadingState();
}

class _FestiveBlossomLoadingState extends State<FestiveBlossomLoading> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(size: Size.square(widget.size), painter: _BlossomPainter(_turn)));
}

class _BlossomPainter extends CustomPainter {
  final Animation<double> turn;

  _BlossomPainter(this.turn) : super(repaint: turn);

  static const _petalColor = Color(0xFFFFC81E);
  static const _stamenColor = Color(0xFFC2410C);

  /// Một cánh trong hệ toạ độ bông hoa bán kính 24.
  static final Path _petal = Path()
    ..moveTo(0, -3)
    ..cubicTo(-10, -9, -9, -22, 0, -23)
    ..cubicTo(9, -22, 10, -9, 0, -3)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.shortestSide / 48);
    for (var k = 0; k < 5; k++) {
      // Cánh thứ k sáng nhất ở nhịp k/5 rồi mờ dần tới khi quay lại lượt.
      final age = (turn.value - k / 5) % 1.0;
      canvas
        ..save()
        ..rotate(k * 2 * math.pi / 5)
        ..drawPath(_petal, Paint()..color = _petalColor.withValues(alpha: 1 - 0.78 * age))
        ..restore();
    }
    final line = Paint()
      ..color = _stamenColor
      ..strokeWidth = 0.9;
    final dot = Paint()..color = _stamenColor;
    for (var k = 0; k < 10; k++) {
      final tip = Offset.fromDirection(k * math.pi / 5 - math.pi / 2, 8.6);
      canvas
        ..drawLine(Offset.zero, tip, line)
        ..drawCircle(tip, 1.2, dot);
    }
  }

  @override
  bool shouldRepaint(_BlossomPainter old) => old.turn != turn;
}

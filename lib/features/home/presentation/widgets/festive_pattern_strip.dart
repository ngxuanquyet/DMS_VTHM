import 'package:flutter/material.dart';

/// Dải hoa văn chữ công vàng trên nền đỏ ở mép trên bảng «Hôm nay» ngày Tết (mockup 4A duyệt 28/12/2026) — hình tĩnh.
class FestivePatternStrip extends StatelessWidget {
  const FestivePatternStrip({super.key});

  /// Viền thẻ đi cùng dải hoa văn.
  static const Color borderColor = Color(0xFFE9C46A);

  static const double height = 10;

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _PatternPainter())),
        ),
      );
}

class _PatternPainter extends CustomPainter {
  const _PatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFFC81E1E));
    final line = Paint()
      ..color = const Color(0xFFFFD24A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    const step = 20.0;
    // Canh giữa để hai đầu dải cụt đều nhau.
    for (var x = (size.width % step) / 2 - step; x < size.width; x += step) {
      canvas.drawPath(
        Path()
          ..moveTo(x, 8.5)
          ..lineTo(x + 16, 8.5)
          ..lineTo(x + 16, 2)
          ..lineTo(x + 5, 2)
          ..lineTo(x + 5, 5.7)
          ..lineTo(x + 11, 5.7),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => false;
}

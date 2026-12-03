import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';

/// An outlined box for item categories and neutral item artwork.
class CampusBoxIcon extends StatelessWidget {
  const CampusBoxIcon({
    required this.color,
    this.size = CampusSpace.lg,
    super.key,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _BoxPainter(color));
}

class _BoxPainter extends CustomPainter {
  const _BoxPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final outline = Path()
      ..moveTo(12, 2)
      ..lineTo(22, 7.5)
      ..lineTo(22, 16.5)
      ..lineTo(12, 22)
      ..lineTo(2, 16.5)
      ..lineTo(2, 7.5)
      ..close()
      ..moveTo(2, 7.5)
      ..lineTo(12, 13)
      ..lineTo(22, 7.5)
      ..moveTo(12, 13)
      ..lineTo(12, 22);
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BoxPainter oldDelegate) => color != oldDelegate.color;
}

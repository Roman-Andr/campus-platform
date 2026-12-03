import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';
import '../theme/campus_colors.dart';

class CampusBrandHeader extends StatelessWidget {
  const CampusBrandHeader({
    required this.title,
    required this.description,
    super.key,
  });

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = CampusColors.of(context);
    final text = theme.textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final heading = constraints.maxWidth < CampusGeometry.target * 7
            ? text.displaySmall
            : text.displayMedium?.copyWith(fontSize: 52, height: 1.12);
        return Column(
          children: [
            ExcludeSemantics(
              child: Container(
                width: CampusGeometry.target + CampusSpace.lg,
                height: CampusGeometry.target + CampusSpace.lg,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: colors.brandGradient,
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.cardRadius,
                  ),
                ),
                child: CustomPaint(
                  size: const Size.square(CampusSpace.xl + CampusSpace.sm),
                  painter: _CapPainter(theme.colorScheme.onPrimary),
                ),
              ),
            ),
            const SizedBox(height: CampusSpace.sm),
            Semantics(
              header: true,
              child: Text(
                title,
                style: heading?.copyWith(
                  color: colors.ink,
                  fontWeight: FontWeight.w700,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: CampusSpace.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: CampusGeometry.target * 6,
              ),
              child: Text(
                description,
                style: text.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontSize: 20,
                  height: 1.35,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        );
      },
    );
  }
}

class CampusUniversityIllustration extends StatelessWidget {
  const CampusUniversityIllustration({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: const Size(CampusSpace.xl * 2 + CampusSpace.md, CampusSpace.xl * 2),
      painter: _UniversityPainter(CampusColors.of(context).ink),
    ),
  );
}

abstract final class CampusButtonStyles {
  static ButtonStyle branded(BuildContext context, {bool compact = false}) {
    final colors = CampusColors.of(context);
    final text = Theme.of(context).textTheme;
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(
        Radius.circular(CampusGeometry.largeControlRadius),
      ),
    );
    return ButtonStyle(
      shape: const WidgetStatePropertyAll(shape),
      minimumSize: WidgetStatePropertyAll(
        Size(
          CampusGeometry.target,
          compact
              ? CampusGeometry.target
              : CampusGeometry.target + CampusSpace.md,
        ),
      ),
      textStyle: WidgetStatePropertyAll(
        (compact ? text.titleMedium : text.titleLarge)?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      backgroundBuilder: (context, states, child) =>
          states.contains(WidgetState.disabled)
          ? child ?? const SizedBox.shrink()
          : Ink(
              decoration: ShapeDecoration(
                gradient: colors.actionGradient,
                shape: shape,
              ),
              child: child,
            ),
    );
  }
}

Paint _outline(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

class _CapPainter extends CustomPainter {
  const _CapPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40, size.height / 40);
    final outline = Path()
      ..moveTo(3, 15)
      ..lineTo(20, 6)
      ..lineTo(37, 15)
      ..lineTo(20, 24)
      ..close()
      ..moveTo(9, 18.5)
      ..lineTo(9, 27)
      ..quadraticBezierTo(9, 30, 13, 31.5)
      ..quadraticBezierTo(20, 35, 27, 31.5)
      ..quadraticBezierTo(31, 30, 31, 27)
      ..lineTo(31, 18.5)
      ..moveTo(37, 15)
      ..lineTo(37, 26);
    canvas.drawPath(outline, _outline(color, 2.7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CapPainter oldDelegate) => color != oldDelegate.color;
}

class _UniversityPainter extends CustomPainter {
  const _UniversityPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 66, size.height / 58);
    final outline = Path()
      ..moveTo(3, 52)
      ..lineTo(63, 52)
      ..moveTo(8, 52)
      ..lineTo(8, 30)
      ..quadraticBezierTo(8, 27, 12, 27)
      ..lineTo(21, 27)
      ..moveTo(58, 52)
      ..lineTo(58, 30)
      ..quadraticBezierTo(58, 27, 54, 27)
      ..lineTo(45, 27)
      ..moveTo(20, 52)
      ..lineTo(20, 28)
      ..quadraticBezierTo(20, 21, 33, 17)
      ..quadraticBezierTo(46, 21, 46, 28)
      ..lineTo(46, 52)
      ..moveTo(27, 52)
      ..lineTo(27, 46)
      ..quadraticBezierTo(27, 40, 33, 40)
      ..quadraticBezierTo(39, 40, 39, 46)
      ..lineTo(39, 52)
      ..moveTo(33, 17)
      ..lineTo(33, 5)
      ..lineTo(44, 8)
      ..lineTo(44, 11)
      ..lineTo(33, 13)
      ..moveTo(15, 37)
      ..lineTo(20, 37)
      ..moveTo(46, 37)
      ..lineTo(51, 37)
      ..moveTo(33, 29)
      ..lineTo(33, 33);
    canvas.drawPath(outline, _outline(color, 2.65));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UniversityPainter oldDelegate) =>
      color != oldDelegate.color;
}

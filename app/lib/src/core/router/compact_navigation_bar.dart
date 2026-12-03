import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design_system/foundations/tokens.dart';
import '../design_system/theme/campus_colors.dart';
import '../l10n/l10n.dart';
import 'destinations.dart';

class CompactNavigationBar extends StatelessWidget {
  const CompactNavigationBar({
    required this.selectedIndex,
    required this.onSelect,
    required this.onCreate,
    super.key,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = CampusColors.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final ink = highContrast ? scheme.onSurface : colors.ink;
    final accent = highContrast ? scheme.onSurface : colors.brandAccent;
    final labelStyle = theme.textTheme.labelSmall!.copyWith(letterSpacing: 0);
    final createStyle = labelStyle.copyWith(fontWeight: FontWeight.w600);
    final l10n = context.l10n;
    final create = l10n.shellCreate;

    Widget destination(CampusDestination item) {
      final selected = selectedIndex == item.index;
      final color = selected ? accent : ink;
      return Expanded(
        child: _NavigationButton(
          key: ValueKey('shell-${item.name}'),
          label: item.label(l10n),
          selected: selected,
          color: color,
          labelStyle: labelStyle.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          ),
          onPressed: () => onSelect(item.index),
          icon: _DestinationIcon(item: item, selected: selected, color: color),
        ),
      );
    }

    return Material(
      key: const Key('shell-compact-bar'),
      color: highContrast ? scheme.surface : colors.canvasGradient.colors[1],
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(CampusGeometry.cardRadius),
        ),
        side: BorderSide(
          color: highContrast
              ? scheme.onSurface
              : scheme.outlineVariant.withValues(alpha: 0.5),
          width: highContrast ? CampusGeometry.focusWidth : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.all(CampusSpace.xs),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final label = TextPainter(
              text: TextSpan(text: create, style: createStyle),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final destinationCount = CampusDestination.values.length;
            final slot = constraints.maxWidth / (destinationCount + 1);
            // Let Create grow for large text while preserving four touch targets.
            final maxCreateWidth =
                constraints.maxWidth - CampusGeometry.target * destinationCount;
            final createWidth = math.min(
              math.max(slot, maxCreateWidth),
              math.max(slot, label.width.ceilToDouble() + CampusSpace.sm),
            );
            label.dispose();
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  destination(CampusDestination.home),
                  destination(CampusDestination.tasks),
                  SizedBox(
                    width: createWidth,
                    child: _NavigationButton(
                      key: const Key('shell-create'),
                      label: create,
                      color: accent,
                      labelStyle: createStyle,
                      onPressed: onCreate,
                      icon: Ink(
                        width: CampusGeometry.target,
                        height: CampusSpace.xl,
                        decoration: ShapeDecoration(
                          color: highContrast ? scheme.primary : null,
                          gradient: highContrast ? null : colors.actionGradient,
                          shape: const StadiumBorder(),
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          size: CampusSpace.lg,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
                  destination(CampusDestination.chats),
                  destination(CampusDestination.profile),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavigationButton extends StatefulWidget {
  const _NavigationButton({
    required this.label,
    required this.color,
    required this.labelStyle,
    required this.onPressed,
    required this.icon,
    this.selected,
    super.key,
  });

  final String label;
  final Color color;
  final TextStyle labelStyle;
  final VoidCallback onPressed;
  final Widget icon;
  final bool? selected;

  @override
  State<_NavigationButton> createState() => _NavigationButtonState();
}

class _NavigationButtonState extends State<_NavigationButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final focusColor = Theme.of(context).colorScheme.onSurface;
    final isDestination = widget.selected != null;
    final style =
        TextButton.styleFrom(
          alignment: Alignment.topCenter,
          foregroundColor: widget.color,
          minimumSize: const Size.square(CampusGeometry.target),
          padding: const EdgeInsets.all(CampusSpace.xs),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(CampusGeometry.controlRadius),
            ),
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(
                    color: focusColor,
                    width: CampusGeometry.focusWidth,
                  )
                : BorderSide.none,
          ),
        );

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      enabled: true,
      focusable: true,
      focused: _focused,
      label: widget.label,
      selected: widget.selected,
      onTap: widget.onPressed,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: TextButton(
          onPressed: widget.onPressed,
          onFocusChange: (focused) => setState(() => _focused = focused),
          style: style,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: CampusSpace.xl,
                child: Center(child: widget.icon),
              ),
              const SizedBox(height: CampusSpace.xs),
              Text(
                widget.label,
                style: widget.labelStyle.copyWith(color: widget.color),
                textAlign: TextAlign.center,
                softWrap: isDestination,
                maxLines: isDestination ? 2 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DestinationIcon extends StatelessWidget {
  const _DestinationIcon({
    required this.item,
    required this.selected,
    required this.color,
  });

  final CampusDestination item;
  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final data = switch ((item, selected)) {
      (CampusDestination.home, true) => Icons.home_rounded,
      (CampusDestination.home, false) => Icons.home_outlined,
      (CampusDestination.tasks, true) => Icons.check_box_rounded,
      (CampusDestination.profile, true) => Icons.person_rounded,
      (CampusDestination.profile, false) => Icons.person_outline_rounded,
      _ => null,
    };
    if (data != null) {
      return Icon(data, size: CampusSpace.lg, color: color);
    }
    return CustomPaint(
      size: const Size.square(CampusSpace.lg),
      painter: _NavigationIconPainter(item, selected, color),
    );
  }
}

class _NavigationIconPainter extends CustomPainter {
  const _NavigationIconPainter(this.item, this.selected, this.color);

  final CampusDestination item;
  final bool selected;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (item == CampusDestination.tasks) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(3, 3, 18, 18),
          const Radius.circular(4),
        ),
        outline,
      );
      final check = Path()
        ..moveTo(8, 12)
        ..lineTo(10.5, 14.5)
        ..lineTo(16, 9);
      canvas.drawPath(check, outline);
    } else {
      final bubble = Path()
        ..moveTo(5, 17)
        ..cubicTo(0, 12, 3, 3.5, 12, 3.5)
        ..cubicTo(17, 3.5, 21.5, 7, 21.5, 12)
        ..cubicTo(21.5, 17.5, 15.5, 21, 9, 19.5)
        ..lineTo(3, 21)
        ..close();
      canvas.drawPath(bubble, selected ? (Paint()..color = color) : outline);
    }
  }

  @override
  bool shouldRepaint(_NavigationIconPainter oldDelegate) =>
      item != oldDelegate.item ||
      selected != oldDelegate.selected ||
      color != oldDelegate.color;
}

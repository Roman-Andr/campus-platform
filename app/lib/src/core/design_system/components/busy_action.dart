import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';

/// An action with duplicate-submit protection. Success belongs to its caller.
class BusyAction extends StatelessWidget {
  const BusyAction({
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.backgroundGradient,
    this.style,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final Gradient? backgroundGradient;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    final gradient = !busy && onPressed != null ? backgroundGradient : null;
    final button = FilledButton(
      style: gradient == null
          ? style
          : (style ?? const ButtonStyle()).copyWith(
              backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
            ),
      onPressed: busy ? null : onPressed,
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: CampusSpace.sm,
        children: [
          if (busy)
            SizedBox.square(
              dimension: CampusSpace.md,
              child: CampusMotion.reduced(context)
                  ? const Icon(Icons.hourglass_top, size: CampusSpace.md)
                  : const CircularProgressIndicator(strokeWidth: 2),
            ),
          Text(label, textAlign: TextAlign.center),
        ],
      ),
    );
    return Semantics(
      liveRegion: busy,
      child: gradient == null
          ? button
          : Material(
              color: Colors.transparent,
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                  gradient: gradient,
                ),
                child: button,
              ),
            ),
    );
  }
}

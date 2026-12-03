import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';

/// The visual cells are announced as one sequence of individual digits.
class ConfirmationCodeDigits extends StatelessWidget {
  const ConfirmationCodeDigits({required this.digits, super.key});

  final String digits;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: digits.split('').join(' '),
      excludeSemantics: true,
      child: Wrap(
        spacing: CampusSpace.xs,
        runSpacing: CampusSpace.xs,
        alignment: WrapAlignment.center,
        children: [
          for (final digit in digits.split(''))
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(
                  CampusGeometry.controlRadius,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: CampusSpace.sm,
                  vertical: CampusSpace.sm,
                ),
                child: Text(
                  digit,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A single native editable field with decorative cells. At large text sizes
/// it uses the standard input layout to preserve the caret and selection.
class ConfirmationCodeField extends StatelessWidget {
  const ConfirmationCodeField({
    required this.controller,
    required this.focusNode,
    required this.readOnly,
    required this.label,
    required this.onChanged,
    required this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool readOnly;
  final String label;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final scaler = MediaQuery.textScalerOf(context);
      final style = theme.textTheme.headlineSmall!.copyWith(
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: colors.onPrimary,
      );
      final probe = TextPainter(
        text: TextSpan(text: '0', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final digitWidth = probe.width;
      final digitHeight = probe.height;
      probe.dispose();
      final width = (constraints.maxWidth - 5 * CampusSpace.xs) / 6;
      final pitch = width + CampusSpace.xs;
      final segmented = width - digitWidth >= CampusSpace.sm * 2;
      const borderless = InputDecoration(
        isCollapsed: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      );
      final input = TextField(
        key: const Key('confirmation-code-input'),
        controller: controller,
        focusNode: focusNode,
        readOnly: readOnly,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        textDirection: TextDirection.ltr,
        style: segmented
            ? style.copyWith(letterSpacing: pitch - digitWidth)
            : null,
        cursorColor: segmented ? colors.onPrimary : null,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        autocorrect: false,
        enableSuggestions: false,
        decoration: segmented ? borderless : InputDecoration(labelText: label),
        onChanged: onChanged,
        onSubmitted: onSubmitted,
      );
      if (!segmented) return input;
      // Text shaping distributes letter spacing on both sides of the glyph.
      // Move the render box half a gap left so the glyphs align with the cells.
      return Semantics(
        label: label,
        child: ListenableBuilder(
          listenable: focusNode,
          builder: (context, child) => SizedBox(
            height: digitHeight + CampusSpace.md * 2,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < 6; index++) ...[
                        if (index > 0) const SizedBox(width: CampusSpace.xs),
                        Expanded(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  colors.primary,
                                  Color.lerp(
                                    colors.primary,
                                    colors.onPrimary,
                                    .12,
                                  )!,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(
                                CampusGeometry.controlRadius,
                              ),
                              border: focusNode.hasFocus
                                  ? Border.all(
                                      color: colors.onPrimary,
                                      width: CampusGeometry.focusWidth,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  left: -CampusSpace.xs / 2,
                  right: -CampusSpace.xs / 2,
                  child: child!,
                ),
              ],
            ),
          ),
          child: input,
        ),
      );
    },
  );
}

import 'package:material_ui/material_ui.dart';

import '../foundations/palette.dart';

/// Semantic colors shared by the Soft Grid palettes.
@immutable
class CampusColors extends ThemeExtension<CampusColors> {
  const CampusColors({
    required this.success,
    required this.onSuccess,
    required this.warning,
    required this.onWarning,
    required this.highlightSurface,
    required this.tintedSurface,
    required this.ink,
    required this.canvasGradient,
    required this.brandGradient,
    required this.actionGradient,
  });

  final Color success;
  final Color onSuccess;
  final Color warning;
  final Color onWarning;
  final Color highlightSurface;
  final Color tintedSurface;
  final Color ink;
  final LinearGradient canvasGradient;
  final LinearGradient brandGradient;
  final LinearGradient actionGradient;

  Color get brandAccent => actionGradient.colors.last;

  /// A palette-aware accent for identity and context cards.
  static LinearGradient accentGradient(ColorScheme scheme) => LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [
      Color.lerp(
        scheme.secondaryContainer,
        scheme.primary,
        scheme.brightness == Brightness.dark ? 0.16 : 0.06,
      )!,
      scheme.surfaceContainer,
    ],
  );

  static CampusColors of(BuildContext context) =>
      Theme.of(context).extension<CampusColors>()!;

  static CampusColors forBrightness(
    Brightness brightness, {
    PaletteId palette = PaletteId.lavender,
  }) {
    final dark = brightness == Brightness.dark;
    // Soft Grid canvas, tint and ink roles, plus the two brand gradient stops.
    final (canvas, tint, ink, brandStart, brandEnd) = switch ((palette, dark)) {
      (PaletteId.lavender, false) => (
        0xfff8f5fc,
        0xffe9dff7,
        0xff231833,
        0xff936ed0,
        0xff704fb8,
      ),
      (PaletteId.lavender, true) => (
        0xff191421,
        0xff372a4d,
        0xfff7f0ff,
        0xffdabfff,
        0xffc5a5f1,
      ),
      (PaletteId.sage, false) => (
        0xfff2f7f1,
        0xffe1f0e0,
        0xff18291c,
        0xff588369,
        0xff336646,
      ),
      (PaletteId.sage, true) => (
        0xff141e17,
        0xff2f4132,
        0xffeff8ed,
        0xffbfe1c2,
        0xffa9d7ae,
      ),
      (PaletteId.sky, false) => (
        0xfff1f7fc,
        0xffe1effa,
        0xff182535,
        0xff4d79a3,
        0xff275b85,
      ),
      (PaletteId.sky, true) => (
        0xff121d28,
        0xff283e53,
        0xffeef7ff,
        0xffc0e0fc,
        0xffa8d3f6,
      ),
      (PaletteId.peach, false) => (
        0xfffcf4ef,
        0xfff9e5db,
        0xff33211a,
        0xffab674b,
        0xff8f422b,
      ),
      (PaletteId.peach, true) => (
        0xff231814,
        0xff493027,
        0xfffff2eb,
        0xffffd0be,
        0xffffc0a7,
      ),
    };
    final canvasColor = Color(canvas);
    final tintColor = Color(tint);
    final start = Color(brandStart);
    final end = Color(brandEnd);
    return CampusColors(
      success: Color(dark ? 0xff254c35 : 0xffd6f3df),
      onSuccess: Color(dark ? 0xffc0edcf : 0xff153d27),
      warning: Color(dark ? 0xff554014 : 0xffffe5b0),
      onWarning: Color(dark ? 0xffffe1a0 : 0xff493200),
      highlightSurface: Color(dark ? 0xff342c25 : 0xfff6eddf),
      tintedSurface: tintColor,
      ink: Color(ink),
      canvasGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 0.5, 1],
        colors: [
          Color.lerp(canvasColor, tintColor, 0.24)!,
          canvasColor,
          Color.lerp(canvasColor, tintColor, 0.16)!,
        ],
      ),
      brandGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 1],
        colors: [start, end],
      ),
      actionGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 1],
        colors: [Color.lerp(start, end, 0.66)!, end],
      ),
    );
  }

  @override
  CampusColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? warning,
    Color? onWarning,
    Color? highlightSurface,
    Color? tintedSurface,
    Color? ink,
    LinearGradient? canvasGradient,
    LinearGradient? brandGradient,
    LinearGradient? actionGradient,
  }) => CampusColors(
    success: success ?? this.success,
    onSuccess: onSuccess ?? this.onSuccess,
    warning: warning ?? this.warning,
    onWarning: onWarning ?? this.onWarning,
    highlightSurface: highlightSurface ?? this.highlightSurface,
    tintedSurface: tintedSurface ?? this.tintedSurface,
    ink: ink ?? this.ink,
    canvasGradient: canvasGradient ?? this.canvasGradient,
    brandGradient: brandGradient ?? this.brandGradient,
    actionGradient: actionGradient ?? this.actionGradient,
  );

  @override
  CampusColors lerp(covariant CampusColors? other, double t) => other == null
      ? this
      : CampusColors(
          success: Color.lerp(success, other.success, t)!,
          onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
          onWarning: Color.lerp(onWarning, other.onWarning, t)!,
          highlightSurface: Color.lerp(
            highlightSurface,
            other.highlightSurface,
            t,
          )!,
          tintedSurface: Color.lerp(tintedSurface, other.tintedSurface, t)!,
          ink: Color.lerp(ink, other.ink, t)!,
          canvasGradient: LinearGradient.lerp(
            canvasGradient,
            other.canvasGradient,
            t,
          )!,
          brandGradient: LinearGradient.lerp(
            brandGradient,
            other.brandGradient,
            t,
          )!,
          actionGradient: LinearGradient.lerp(
            actionGradient,
            other.actionGradient,
            t,
          )!,
        );
}

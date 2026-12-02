import 'package:material_ui/material_ui.dart';

/// Semantic colors shared by the Soft Grid palettes.
@immutable
class CampusColors extends ThemeExtension<CampusColors> {
  const CampusColors({
    required this.success,
    required this.onSuccess,
    required this.warning,
    required this.onWarning,
    required this.highlightSurface,
  });

  final Color success;
  final Color onSuccess;
  final Color warning;
  final Color onWarning;
  final Color highlightSurface;

  static CampusColors of(BuildContext context) =>
      Theme.of(context).extension<CampusColors>()!;

  static CampusColors forBrightness(Brightness brightness) =>
      brightness == Brightness.light
      ? const CampusColors(
          success: Color(0xffd6f3df),
          onSuccess: Color(0xff153d27),
          warning: Color(0xffffe5b0),
          onWarning: Color(0xff493200),
          highlightSurface: Color(0xfff6eddf),
        )
      : const CampusColors(
          success: Color(0xff254c35),
          onSuccess: Color(0xffc0edcf),
          warning: Color(0xff554014),
          onWarning: Color(0xffffe1a0),
          highlightSurface: Color(0xff342c25),
        );

  @override
  CampusColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? warning,
    Color? onWarning,
    Color? highlightSurface,
  }) => CampusColors(
    success: success ?? this.success,
    onSuccess: onSuccess ?? this.onSuccess,
    warning: warning ?? this.warning,
    onWarning: onWarning ?? this.onWarning,
    highlightSurface: highlightSurface ?? this.highlightSurface,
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
        );
}

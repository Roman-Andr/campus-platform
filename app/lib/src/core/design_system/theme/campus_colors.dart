import 'package:material_ui/material_ui.dart';

/// Shared accent and status colors for both brightness modes.
@immutable
class CampusColors extends ThemeExtension<CampusColors> {
  const CampusColors({
    required this.success,
    required this.onSuccess,
    required this.warning,
    required this.onWarning,
    required this.warmContainer,
    required this.onWarmContainer,
  });

  final Color success;
  final Color onSuccess;
  final Color warning;
  final Color onWarning;
  final Color warmContainer;
  final Color onWarmContainer;

  static CampusColors of(BuildContext context) =>
      Theme.of(context).extension<CampusColors>()!;

  static CampusColors forBrightness(Brightness brightness) =>
      brightness == Brightness.light
      ? const CampusColors(
          success: Color(0xffd6f3df),
          onSuccess: Color(0xff153d27),
          warning: Color(0xffffe5b0),
          onWarning: Color(0xff493200),
          warmContainer: Color(0xfffae9c9),
          onWarmContainer: Color(0xff422c14),
        )
      : const CampusColors(
          success: Color(0xff254c35),
          onSuccess: Color(0xffc0edcf),
          warning: Color(0xff554014),
          onWarning: Color(0xffffe1a0),
          warmContainer: Color(0xff4c3823),
          onWarmContainer: Color(0xffffe4b8),
        );

  @override
  CampusColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? warning,
    Color? onWarning,
    Color? warmContainer,
    Color? onWarmContainer,
  }) => CampusColors(
    success: success ?? this.success,
    onSuccess: onSuccess ?? this.onSuccess,
    warning: warning ?? this.warning,
    onWarning: onWarning ?? this.onWarning,
    warmContainer: warmContainer ?? this.warmContainer,
    onWarmContainer: onWarmContainer ?? this.onWarmContainer,
  );

  @override
  CampusColors lerp(covariant CampusColors? other, double t) => other == null
      ? this
      : CampusColors(
          success: Color.lerp(success, other.success, t)!,
          onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
          onWarning: Color.lerp(onWarning, other.onWarning, t)!,
          warmContainer: Color.lerp(warmContainer, other.warmContainer, t)!,
          onWarmContainer: Color.lerp(
            onWarmContainer,
            other.onWarmContainer,
            t,
          )!,
        );
}

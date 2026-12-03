import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';
import '../theme/campus_colors.dart';

abstract final class CampusFieldStyles {
  static InputDecoration tinted(BuildContext context, InputDecoration base) {
    final colors = CampusColors.of(context);
    const radius = BorderRadius.all(
      Radius.circular(CampusGeometry.largeControlRadius),
    );
    return base.copyWith(
      filled: true,
      fillColor: colors.tintedSurface,
      enabledBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(
          color: colors.brandAccent,
          width: CampusGeometry.focusWidth,
        ),
      ),
    );
  }
}

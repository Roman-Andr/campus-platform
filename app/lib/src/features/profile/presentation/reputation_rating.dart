import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';

/// An aggregate supplied by the server. This presentation has no rating
/// controls and never derives stars or a count from loaded review pages.
class ReputationRating extends StatelessWidget {
  const ReputationRating({
    required this.label,
    required this.rated,
    this.countLabel,
    this.labelKey,
    super.key,
  });

  final String label;
  final bool rated;
  final String? countLabel;
  final Key? labelKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.sm,
      children: [
        ExcludeSemantics(
          child: Icon(
            rated ? Icons.star_rounded : Icons.star_border_rounded,
            color: theme.colorScheme.primary,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CampusSpace.xs,
            children: [
              Text(label, key: labelKey, style: theme.textTheme.titleMedium),
              if (countLabel case final count?)
                Text(count, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

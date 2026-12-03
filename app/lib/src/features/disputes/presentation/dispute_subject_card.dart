import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/presentation/listing_photos.dart';
import '../../listings/presentation/status_labels.dart';

class DisputeSubjectCard extends StatelessWidget {
  const DisputeSubjectCard({
    required this.listing,
    required this.subject,
    this.onTap,
    super.key,
  });

  final ListingOutput listing;
  final String subject;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final semantic = CampusColors.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [colors.surfaceContainerLow, colors.secondaryContainer],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: CampusSpace.page,
            child: Row(
              spacing: CampusSpace.md,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                  child: SizedBox.square(
                    dimension: CampusGeometry.target + CampusSpace.xl,
                    child: ListingPreview(listing: listing),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: CampusSpace.xs,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: semantic.highlightSurface,
                          borderRadius: BorderRadius.circular(
                            CampusGeometry.controlRadius,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.symmetric(
                            horizontal: CampusSpace.sm,
                            vertical: CampusSpace.xs,
                          ),
                          child: Text(
                            listingKindName(context.l10n, listing.kind),
                            style: theme.textTheme.labelMedium,
                          ),
                        ),
                      ),
                      Text(
                        listing.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        listing.authorName,
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(subject, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                if (onTap != null)
                  const ExcludeSemantics(child: Icon(Icons.chevron_right)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/domain/feed.dart';
import '../../listings/presentation/listing_photos.dart';
import '../../listings/presentation/status_labels.dart';

String reviewScenarioName(AppLocalizations l, String kind) =>
    switch (FeedKind.fromApi(kind)) {
      FeedKind.exchange => l.reviewExchangeScenario,
      FeedKind.loan => l.reviewLoanScenario,
      FeedKind.giveaway => l.reviewGiveawayScenario,
      null => l.reviewSummaryTitle,
      _ => listingKindName(l, kind),
    };

IconData reviewScenarioIcon(String kind) => switch (FeedKind.fromApi(kind)) {
  FeedKind.exchange => Icons.swap_horiz,
  FeedKind.giveaway || FeedKind.loan => Icons.inventory_2_outlined,
  FeedKind.skill => Icons.school_outlined,
  FeedKind.event => Icons.event_outlined,
  FeedKind.ride => Icons.directions_car_outlined,
  FeedKind.help => Icons.volunteer_activism_outlined,
  FeedKind.lostAndFound => Icons.manage_search,
  FeedKind.purchase => Icons.shopping_basket_outlined,
  _ => Icons.rate_review_outlined,
};

class ReviewInteractionHeader extends StatelessWidget {
  const ReviewInteractionHeader({
    required this.listing,
    required this.kind,
    required this.completed,
    super.key,
  });

  final ListingOutput? listing;
  final String kind;
  final String? completed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listing = this.listing;
    final icon = reviewScenarioIcon(kind);
    final details = Column(
      spacing: CampusSpace.xs,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (listing != null)
          Text(
            listing.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ScopeBadge(label: reviewScenarioName(context.l10n, kind), icon: icon),
        if (completed case final time?)
          ScopeBadge(label: time, icon: Icons.event_outlined),
      ],
    );
    return AccentSurface(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final preview =
              listing != null && (listing.previewUrl?.isNotEmpty ?? false)
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                  child: SizedBox.square(
                    dimension: CampusSpace.xl + CampusGeometry.target,
                    child: ListingPreview(listing: listing),
                  ),
                )
              : ExcludeSemantics(
                  child: Icon(
                    icon,
                    color: colors.primary,
                    size: CampusSpace.xl,
                  ),
                );
          final stack =
              MediaQuery.textScalerOf(context).scale(CampusSpace.md) >
              CampusSpace.lg;
          return stack
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CampusSpace.sm,
                  children: [preview, details],
                )
              : Row(
                  spacing: CampusSpace.md,
                  children: [
                    preview,
                    Expanded(child: details),
                  ],
                );
        },
      ),
    );
  }
}

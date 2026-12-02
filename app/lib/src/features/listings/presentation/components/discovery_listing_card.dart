import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';
import '../../domain/event.dart';
import '../../domain/feed.dart';
import '../../domain/purchase.dart';
import '../../domain/skills.dart';
import '../listing_photos.dart';
import '../status_labels.dart';

class DiscoveryListingCard extends StatelessWidget {
  const DiscoveryListingCard({
    required this.item,
    required this.onOpen,
    required this.saveAction,
    this.compact = false,
    super.key,
  });

  final ListingOutput item;
  final VoidCallback onOpen;
  final Widget saveAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final typography = theme.textTheme;
    final colors = theme.colorScheme;
    final kind = FeedKind.fromApi(item.kind);
    final seats = eventSeatsText(l, item.remainingPlaces);
    final direction = skillDirectionOf(item);
    final pinned = isPinnedAt(item, clock.now());
    final status = listingStatusLabel(l, item.status);
    final hasPreview = item.previewUrl?.isNotEmpty ?? false;
    final showStatus = !compact || item.status != ListingStatus.active;
    final details = [
      item.authorName,
      if (isPurchase(item)) purchaseCollectedLabel(l, item),
      if (kind == FeedKind.loan && item.loanDays != null)
        l.loanPeriodShort(item.loanDays!),
      if (kind == FeedKind.event && seats.isNotEmpty) seats,
      if (direction != null) skillDirectionLabel(l, direction),
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      color: compact ? colors.surface : null,
      shape: compact
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
              side: BorderSide(color: colors.outlineVariant),
            )
          : null,
      margin: const EdgeInsets.only(bottom: CampusSpace.sm),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.all(CampusSpace.sm),
                child: Row(
                  children: [
                    if (!compact)
                      ListingThumbnail(listing: item)
                    else if (hasPreview)
                      SizedBox(
                        width: CampusSpace.xl * 3,
                        height: CampusSpace.xl * 2 + CampusSpace.sm,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            CampusGeometry.controlRadius,
                          ),
                          child: ListingPreview(
                            listing: item,
                            imageKey: Key('listing-thumbnail-${item.id}'),
                          ),
                        ),
                      )
                    else
                      _ListingKindIcon(kind: kind),
                    const SizedBox(width: CampusSpace.sm),
                    Expanded(
                      child: Column(
                        spacing: compact ? 0 : CampusSpace.xs,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: CampusSpace.xs,
                            runSpacing: CampusSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (pinned)
                                Icon(
                                  Icons.push_pin,
                                  size: CampusSpace.md,
                                  semanticLabel: l.feedPinned,
                                ),
                              if (compact) ...[
                                Text(
                                  kind == null
                                      ? status
                                      : listingKindName(l, kind.apiValue),
                                  style: typography.labelMedium?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (kind != null && showStatus)
                                  Text(status, style: typography.labelMedium),
                              ] else ...[
                                StatusLabel(
                                  data: StatusViewData(
                                    label: kind == null
                                        ? status
                                        : listingKindName(l, kind.apiValue),
                                  ),
                                ),
                                if (kind != null)
                                  StatusLabel(
                                    data: StatusViewData(label: status),
                                  ),
                              ],
                            ],
                          ),
                          Text(
                            item.title,
                            style: compact
                                ? typography.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  )
                                : typography.titleSmall,
                          ),
                          Text(
                            details.join(' · '),
                            style: compact
                                ? typography.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  )
                                : typography.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          saveAction,
        ],
      ),
    );
  }
}

class _ListingKindIcon extends StatelessWidget {
  const _ListingKindIcon({required this.kind});

  final FeedKind? kind;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (kind) {
      FeedKind.giveaway ||
      FeedKind.exchange ||
      FeedKind.loan => Icons.inventory_2_outlined,
      FeedKind.skill => Icons.school_outlined,
      FeedKind.publication => Icons.campaign_outlined,
      FeedKind.event => Icons.event_outlined,
      FeedKind.help => Icons.volunteer_activism_outlined,
      FeedKind.purchase => Icons.shopping_basket_outlined,
      null => Icons.article_outlined,
    };
    return ExcludeSemantics(
      child: Container(
        width: CampusGeometry.target,
        height: CampusGeometry.target,
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
        ),
        child: Icon(icon, color: colors.onSecondaryContainer),
      ),
    );
  }
}

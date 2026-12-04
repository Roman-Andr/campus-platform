import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/design_system/theme/campus_colors.dart';
import '../../../../core/l10n/l10n.dart';
import '../../domain/event.dart';
import '../../domain/feed.dart';
import '../../domain/lost_and_found.dart';
import '../../domain/purchase.dart';
import '../../domain/skills.dart';
import '../listing_photos.dart';
import '../status_labels.dart';
import 'food_time_left.dart';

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
    final palette = CampusColors.of(context);
    final kind = FeedKind.fromApi(item.kind);
    final seats = eventSeatsText(l, item.remainingPlaces);
    final direction = skillDirectionOf(item);
    final pinned = isPinnedAt(item, clock.now());
    final status = listingStatusLabel(l, item.status);
    final hasPreview = item.previewUrl?.isNotEmpty ?? false;
    final details = [
      item.authorName,
      if (item.lostAndFoundDetails case final notice?)
        lostAndFoundDirectionLabel(l, notice.direction),
      if (isPurchase(item)) purchaseCollectedLabel(l, item),
      if (kind == FeedKind.loan && item.loanDays != null)
        l.loanPeriodShort(item.loanDays!),
      if ((kind == FeedKind.event || kind == FeedKind.ride) && seats.isNotEmpty)
        seats,
      if (direction != null) skillDirectionLabel(l, direction),
    ];
    final metadata = Column(
      spacing: compact && !hasPreview ? 0 : CampusSpace.xs,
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
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.tintedSurface,
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CampusSpace.sm - CampusSpace.xs / 2,
                    vertical: CampusSpace.xs / 2,
                  ),
                  child: Text(
                    kind == null ? status : listingKindName(l, kind.apiValue),
                    style: typography.labelMedium?.copyWith(
                      color: palette.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (kind != null)
                Text(
                  status,
                  style: typography.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ] else ...[
              StatusLabel(
                data: StatusViewData(
                  label: kind == null
                      ? status
                      : listingKindName(l, kind.apiValue),
                ),
              ),
              if (kind != null)
                StatusLabel(data: StatusViewData(label: status)),
            ],
          ],
        ),
        Text(
          listingDisplayTitle(l, item),
          style: compact
              ? typography.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                )
              : typography.titleSmall,
        ),
        Text(
          details.join(' · '),
          style: compact
              ? typography.bodySmall?.copyWith(color: colors.onSurfaceVariant)
              : typography.bodySmall,
        ),
        if (item.expiresAt case final deadline?
            when item.isFood &&
                (item.status == ListingStatus.active ||
                    item.status == ListingStatus.busy))
          FoodTimeLeft(deadline, style: typography.bodySmall),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stackThumbnail =
            compact &&
            constraints.maxWidth < CampusGeometry.target * 10 &&
            MediaQuery.textScalerOf(context).scale(CampusSpace.md) >=
                CampusSpace.lg;
        final widePhoto = constraints.maxWidth >= CampusGeometry.target * 7;
        final photoWidth = widePhoto
            ? CampusGeometry.photoWidth - CampusSpace.md
            : CampusSpace.xl * 3;
        final photoHeight = widePhoto || stackThumbnail
            ? CampusSpace.xl * 3 + CampusSpace.xs
            : CampusSpace.xl * 2 + CampusSpace.sm;
        final thumbnail = !compact
            ? ListingThumbnail(listing: item)
            : hasPreview
            ? SizedBox(
                width: stackThumbnail ? double.infinity : photoWidth,
                height: photoHeight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.largeControlRadius,
                  ),
                  child: ListingPreview(
                    listing: item,
                    imageKey: Key('listing-thumbnail-${item.id}'),
                  ),
                ),
              )
            : _ListingKindIcon(kind: kind);

        return Card(
          clipBehavior: Clip.antiAlias,
          color: compact ? colors.surface : null,
          shape: compact
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.largeControlRadius,
                  ),
                  side: BorderSide(color: palette.tintedSurface),
                )
              : null,
          margin: const EdgeInsets.only(bottom: CampusSpace.sm),
          child: Row(
            crossAxisAlignment: stackThumbnail
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Expanded(
                child: InkWell(
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.all(CampusSpace.sm),
                    child: stackThumbnail
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: CampusSpace.sm,
                            children: [thumbnail, metadata],
                          )
                        : Row(
                            spacing: CampusSpace.sm,
                            children: [
                              thumbnail,
                              Expanded(child: metadata),
                            ],
                          ),
                  ),
                ),
              ),
              saveAction,
            ],
          ),
        );
      },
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
      FeedKind.ride => Icons.directions_car_outlined,
      FeedKind.help => Icons.volunteer_activism_outlined,
      FeedKind.lostAndFound => Icons.manage_search,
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

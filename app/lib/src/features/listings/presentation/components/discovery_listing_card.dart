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
    super.key,
  });

  final ListingOutput item;
  final VoidCallback onOpen;
  final Widget saveAction;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final typography = Theme.of(context).textTheme;
    final kind = FeedKind.fromApi(item.kind);
    final seats = eventSeatsText(l, item.remainingPlaces);
    final direction = skillDirectionOf(item);
    final pinned = isPinnedAt(item, clock.now());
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
                    ListingThumbnail(listing: item),
                    const SizedBox(width: CampusSpace.sm),
                    Expanded(
                      child: Column(
                        spacing: CampusSpace.xs,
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
                              StatusLabel(
                                data: StatusViewData(
                                  label: kind == null
                                      ? listingStatusLabel(l, item.status)
                                      : listingKindName(l, kind.apiValue),
                                ),
                              ),
                              if (kind != null &&
                                  item.status != ListingStatus.active)
                                StatusLabel(
                                  data: StatusViewData(
                                    label: listingStatusLabel(l, item.status),
                                  ),
                                ),
                            ],
                          ),
                          Text(item.title, style: typography.titleSmall),
                          Text(
                            details.join(' · '),
                            style: typography.bodySmall,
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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../calendar/presentation/add_to_calendar.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../profile/application/my_profile.dart';
import '../application/events.dart';
import '../application/listings.dart';
import '../domain/event.dart';
import '../domain/purchase.dart';
import 'attendance_screen.dart';
import 'cancellation.dart';
import 'components/listing_trust.dart';
import 'components/service_listing_layout.dart';
import 'event_no_show_screen.dart';
import 'event_screen.dart';
import 'interaction_widgets.dart';
import 'listing_photos.dart';
import 'listing_share_button.dart';
import 'listings_screens.dart';
import 'my_screens.dart';
import 'publication_screen.dart';
import 'purchase_screen.dart';
import 'view_data/listing_status_data.dart';

class CollectiveListingScreen extends ConsumerWidget {
  const CollectiveListingScreen({required this.listing, super.key});

  final AsyncValue<ListingOutput> listing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final item = listing.requireValue;
    final user = ref.watch(myProfileProvider).value;
    final owner = item.authorId == user?.id;
    final viewer = user != null && !owner;
    final participant =
        viewer &&
        switch (user.accountType) {
          UserOutputAccountType.student => true,
          UserOutputAccountType.employee => item.audience == Audience.community,
          _ => false,
        };
    final event = usesEventSignup(item.kind);
    final purchase = isPurchase(item);
    final fresh = listing is AsyncData;
    return ListingDetailPage(
      clubPageId: item.clubPageId,
      title: item.title,
      translationListing: item,
      appBarTitle: l.listingDetails,
      appBarActions: [
        if (fresh && ListingShareButton.available(item))
          ListingShareButton(listing: item),
        if (viewer &&
            fresh &&
            item.status != ListingStatus.hidden &&
            item.status != ListingStatus.draft)
          ReportContentButton(
            type: ComplaintTargetType.listing,
            id: item.id,
            subject: item.title,
          ),
      ],
      labels: [
        StatusLabel(data: StatusViewData(label: listingKindName(l, item.kind))),
        if (item.status != ListingStatus.active &&
            !(purchase && item.status == ListingStatus.cancelled))
          StatusLabel(data: listingStatusData(l, item.status)),
      ],
      description: item.description,
      author: AuthorViewData(
        name: item.authorName,
        redactedLabel: l.listingStatusUnknown,
      ),
      authorTrailing: viewer
          ? ListingAuthorReviewsButton(authorId: item.authorId)
          : null,
      favorite: FavoriteButton(listing: item),
      gallery: ListingGallery(id: item.id, immersive: true),
      chat: viewer
          ? ListingChatButton(recipientId: item.authorId, listingId: item.id)
          : null,
      summary: [
        if (listing.error case final error?)
          InlineNotice(
            message: listingFailureMessage(l, error),
            tone: NoticeTone.warning,
            action: TextButton(
              onPressed: () => refreshListings(ref),
              child: Text(l.errorRetry),
            ),
          ),
        if (item.hiddenReason case final reason?)
          InlineNotice(
            message: l.listingHiddenReason(reason),
            tone: NoticeTone.warning,
          ),
        if (event)
          ListingDetailCard(
            children: [
              EventSummary(
                listing: item,
                showEmptySeats: !participant,
                showIcons: true,
              ),
            ],
          )
        else if (purchase)
          PurchaseSummary(listing: item)
        else
          PublicationDetails(item: item),
        if (event || purchase)
          ListingDetailCard(
            children: [
              ScopeBadge(label: scopeName(l, item.visibility)),
              const SizedBox(height: CampusSpace.xs),
              ScopeBadge(
                icon: Icons.groups_outlined,
                label: switch (item.audience) {
                  AudienceKnown(value: AudienceValue.students) =>
                    l.listingStudents,
                  AudienceKnown(value: AudienceValue.community) =>
                    l.listingCommunity,
                  _ => l.listingStatusUnknown,
                },
              ),
            ],
          ),
        if (item.trustMinCompleted > 0 || item.trustNoUncontestedNoShows)
          ListingTrustRequirements(listing: item),
      ],
      details: [
        if (event) ...[
          if (participant) EventSeatSection(listing: item, fresh: fresh),
          if (owner) EventParticipantsList(listingId: item.id),
          if (fresh && owner) EventAttendanceOwnerAction(item: item),
          if (fresh &&
              participant &&
              (item.kind != rideKind ||
                  ref.watch(eventSeatProvider(item.id)).value?.status ==
                      EventSeatStatus.registered))
            EventAttendanceParticipantAction(item: item),
          if (user != null) EventNoShowAction(item: item),
          if (item.kind == 'event' &&
              fresh &&
              user != null &&
              item.status != ListingStatus.draft &&
              item.status != ListingStatus.hidden)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AddToCalendar(listingId: item.id),
            ),
        ],
        if (purchase) ...[
          if (purchaseStageOf(item) == PurchaseStage.fixed)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('purchase-refresh'),
                onPressed: listing.isLoading
                    ? null
                    : () => refreshListings(ref),
                child: Text(l.purchaseRefreshData),
              ),
            ),
          if (owner)
            PurchaseCompositionSection(
              listingId: item.id,
              listing: item,
              fresh: fresh,
            ),
          if (participant) PurchaseShareSection(listing: item, fresh: fresh),
        ],
        if (user != null && (event || purchase))
          ListingGroupChatButton(
            listingId: item.id,
            kind: event ? signupGroupKind(item.kind) : ListChatsKind.purchase,
          ),
        if (owner && fresh)
          if (event || purchase)
            Wrap(
              spacing: CampusSpace.sm,
              runSpacing: CampusSpace.sm,
              children: [
                if (event) EventOwnerActions(item: item),
                if (listingCanBeCancelled(item))
                  CancelListingAction(
                    item: item,
                    after: () => ScaffoldMessenger.maybeOf(context)
                        ?.showSnackBar(
                          SnackBar(content: Text(l.listingCancelled)),
                        ),
                  ),
              ],
            )
          else
            PublicationActions(item: item),
      ],
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../application/listings.dart';
import '../application/waitlist.dart';
import 'interaction_timeline_screen.dart';
import 'waitlist_widgets.dart';

/// The place offered to the user, opened from the queue or a notification.
class PlaceOfferScreen extends ConsumerWidget {
  const PlaceOfferScreen({
    required this.listingId,
    this.entryId,
    this.revision,
    this.expiresAt,
    super.key,
  });

  final String listingId;
  final String? entryId;
  final String? revision;
  final DateTime? expiresAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final id = entryId;
    final provider = id == null
        ? myWaitlistEntryProvider(listingId)
        : waitlistEntryByIdProvider((listingId, id));
    final snapshot = ref.watch(provider);
    final entry = snapshot.value;
    final listing = ref.watch(listingProvider(listingId));
    final error = snapshot.error;
    final listingPath = '/listings/${Uri.encodeComponent(listingId)}';
    final replaced =
        entry != null &&
        (revision != null
            ? revision != entry.offerRevision
            : expiresAt != null &&
                  !(entry.offerExpiresAt?.isAtSameMomentAs(expiresAt!) ??
                      false));
    final interactionId = !replaced && entry?.status == WaitlistStatus.claimed
        ? entry?.interactionId
        : null;

    return FlowScaffold(
      title: l.offerTitle,
      footer: [
        if (interactionId != null && !snapshot.isLoading && error == null)
          FilledButton(
            onPressed: () =>
                context.push(interactionTimelinePath(listingId, interactionId)),
            child: Text(l.notificationsOpenInteraction),
          ),
        TextButton(
          onPressed: () => context.push(listingPath),
          child: Text(l.offerOpenListing),
        ),
      ],
      children: [
        if (error != null)
          InlineNotice(
            message: apiFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: Text(l.errorRetry),
            ),
          )
        else if (snapshot.isLoading)
          const LinearProgressIndicator()
        else if (entry == null ||
            replaced ||
            entry.status != WaitlistStatus.offered)
          InlineNotice(
            message: replaced
                ? l.offerRevoked
                : switch (entry?.status) {
                    WaitlistStatus.claimed => l.activityOfferClaimed,
                    WaitlistStatus.declined => l.offerDeclined,
                    WaitlistStatus.expired => l.offerExpired,
                    WaitlistStatus.left when entry?.offeredAt != null =>
                      l.offerDeclined,
                    WaitlistStatus.removed || WaitlistStatus.waiting
                        when entry?.offeredAt != null =>
                      l.offerRevoked,
                    _ => l.offerUnavailable,
                  },
          )
        else
          PlaceOfferCard(
            entry: entry,
            title: listing.value?.title,
            onAccepted: () {
              if (id == null) context.go('/my-listings');
            },
            onDeclined: () {
              if (id == null) {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(listingPath);
                }
              }
            },
          ),
      ],
    );
  }
}

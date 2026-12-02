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
import 'waitlist_widgets.dart';

/// The place offered to the user, opened from the `listing.offer` notification.
///
/// The offer is read from the server. When a link names an entry, the active
/// entry must match before the screen exposes its actions.
class PlaceOfferScreen extends ConsumerWidget {
  const PlaceOfferScreen({required this.listingId, this.entryId, super.key});

  final String listingId;
  final String? entryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = myWaitlistEntryProvider(listingId);
    final snapshot = ref.watch(provider);
    final entry = snapshot.value;
    final listing = ref.watch(listingProvider(listingId));
    final error = snapshot.error;
    return FlowScaffold(
      title: l.offerTitle,
      footer: [
        TextButton(
          onPressed: () => context.push('/listings/$listingId'),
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
            entry.status != WaitlistStatus.offered ||
            (entryId != null && entryId != entry.id))
          InlineNotice(message: l.offerUnavailable)
        else
          PlaceOfferCard(
            entry: entry,
            title: listing.value?.title,
            onAccepted: () => context.go('/my-listings'),
            onDeclined: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/listings/$listingId');
              }
            },
          ),
      ],
    );
  }
}

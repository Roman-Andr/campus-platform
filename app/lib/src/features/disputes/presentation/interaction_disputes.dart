import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../listings/domain/no_show.dart';
import '../application/disputes.dart';
import 'dispute_form.dart';
import 'dispute_labels.dart';

final paymentDisputeStateProvider = FutureProvider.autoDispose
    .family<PaymentStateOutput, String>(
      (ref, listingId) => ref
          .watch(campusApiProvider)
          .listings
          .myPaymentState(listingId: listingId),
      retry: (_, _) => null,
    );

final pointsDisputeEligibilityProvider = FutureProvider.autoDispose
    .family<PointsDisputeEligibility, (String, String)>(
      (ref, ids) => ref
          .watch(campusApiProvider)
          .disputes
          .getPointsDisputeEligibility(
            listingId: ids.$1,
            interactionId: ids.$2,
          ),
      retry: (_, _) => null,
    );

class InteractionDisputes extends ConsumerWidget {
  const InteractionDisputes({
    required this.listing,
    required this.interactionId,
    required this.isPurchaseParticipant,
    this.completedService = false,
    super.key,
  });

  final ListingOutput listing;
  final String interactionId;
  final bool isPurchaseParticipant;
  final bool completedService;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ids = (listing.id, interactionId);
    final cases = ref.watch(interactionDisputesProvider(ids)).value?.items;
    final paymentProvider = paymentDisputeStateProvider(listing.id);
    final payment = isPurchaseParticipant ? ref.watch(paymentProvider) : null;
    // The endpoint describes the latest share, which may be different from
    // the interaction whose history is currently open.
    final current =
        payment is AsyncData && payment?.value?.interactionId == interactionId
        ? payment?.value
        : null;
    final pointsProvider = pointsDisputeEligibilityProvider(ids);
    final pointsDeadline = completedService
        ? ref.watch(pointsProvider).value?.closesAt
        : null;
    final cityTime = noShowCityTime(listing, l);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in cases ?? const <DisputeSummaryOut>[])
          TextButton.icon(
            onPressed: () => context.push(AppRoutes.disputeOf(entry.id)),
            icon: const Icon(Icons.history),
            label: Text(
              '${disputeKindLabel(l, entry.kind)} · ${disputeStatusLabel(l, entry.status)}',
            ),
          ),
        if (pointsDeadline != null &&
            !(cases?.any((entry) => entry.kind == DisputeKind.points) ?? false))
          OutlinedButton(
            key: const Key('points-open-dispute'),
            onPressed: () => unawaited(
              openDisputeForm(
                context,
                listing: listing,
                interactionId: interactionId,
                kind: DisputeKind.points,
                deadline: pointsDeadline,
                reloadSubject: () async {
                  if (context.mounted) ref.invalidate(pointsProvider);
                },
              ),
            ),
            child: Text(l.disputeOpenPoints),
          ),
        if (current != null && current.canDispute) ...[
          if (current.disputeClosesAt case final deadline?)
            Text(l.eventNoShowDisputeUntil(cityTime(deadline))),
          OutlinedButton(
            key: const Key('payment-open-dispute'),
            onPressed: () => unawaited(
              openDisputeForm(
                context,
                listing: listing,
                interactionId: interactionId,
                kind: DisputeKind.payment,
                deadline: current.disputeClosesAt,
                reloadSubject: () async {
                  if (context.mounted) ref.invalidate(paymentProvider);
                },
              ),
            ),
            child: Text(l.disputeOpenPayment),
          ),
        ] else if (current?.disputeAvailableAt case final at?
            when current!.status.toJson() == 'claimed' &&
                current.serverTime.isBefore(at))
          Text(l.disputeAvailableAt(cityTime(at))),
      ],
    );
  }
}

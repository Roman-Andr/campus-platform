import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/metadata.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../application/listings.dart';
import '../application/no_meeting.dart';
import '../application/no_show.dart';
import '../domain/no_show.dart';
import 'interaction_timeline_screen.dart';
import 'status_labels.dart';

class ListingAuthorReviewsButton extends StatelessWidget {
  const ListingAuthorReviewsButton({required this.authorId, super.key});

  final String authorId;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.rate_review_outlined),
    tooltip: context.l10n.profileReputationAndReviews,
    onPressed: () => context.push(AppRoutes.userReviewsOf(authorId)),
  );
}

/// The interaction can end as 'did not take place' even when there is no
/// counted no-show. The marks endpoint determines the current charge.
String currentInteractionStatusLabel(
  AppLocalizations l,
  WidgetRef ref,
  InteractionOutput item,
) {
  if (item.status != InteractionStatus.noShow) {
    return interactionStatusLabel(l, item.status);
  }
  final state = ref
      .watch(interactionNoShowProvider((item.listingId, item.id)))
      .value;
  return noShowInteractionLabel(l, state);
}

String noShowInteractionLabel(AppLocalizations l, NoShowOutput? state) {
  if (state == null) return l.disputeInteractionNotHeld;
  if (noShowDisputeOpen(state) ||
      state.marks.any((mark) => mark.status == NoShowStatus.disputed)) {
    return l.disputeNoShowUnderReview;
  }
  if (state.marks.any((mark) => mark.status == NoShowStatus.counted)) {
    return l.reservationNoShow;
  }
  if (state.marks.any((mark) => mark.status == NoShowStatus.removed)) {
    return l.disputeDecisionLift;
  }
  return l.disputeInteractionNotHeld;
}

/// The status of an interaction and, once it is rejected or cancelled, the
/// reason the server recorded. An author cancellation carries its reason;
/// a participant cancellation has none, so only the status is shown then.
class InteractionStatusText extends ConsumerWidget {
  const InteractionStatusText({
    required this.item,
    this.showStatus = true,
    this.asLabel = false,
    super.key,
  });
  final InteractionOutput item;
  final bool showStatus;
  final bool asLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (item.status == InteractionStatus.completed &&
        interactionWithoutMeeting(item)) {
      return Text(
        l.noMeetingCompletedStatus,
        key: Key('interaction-without-meeting-${item.id}'),
      );
    }
    final label = showStatus
        ? currentInteractionStatusLabel(l, ref, item)
        : null;
    final status = switch (label) {
      null => null,
      _ when asLabel => StatusLabel(
        data: StatusViewData(
          label: label,
          tone: switch (item.status) {
            InteractionStatus.completed ||
            InteractionStatus.accepted => NoticeTone.success,
            InteractionStatus.rejected ||
            InteractionStatus.noShow => NoticeTone.warning,
            _ => NoticeTone.information,
          },
        ),
      ),
      _ => Text(label),
    };
    final authorReason =
        item.status == InteractionStatus.cancelled &&
            item.cancelledBy?.toJson() == 'author'
        ? item.cancellationReason?.trim()
        : null;
    if (authorReason != null && authorReason.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?status,
          Text(
            l.listingCancelledByAuthor(authorReason),
            key: Key('author-cancellation-${item.id}'),
          ),
        ],
      );
    }
    if (item.status != InteractionStatus.rejected &&
        item.status != InteractionStatus.cancelled) {
      return status ?? const SizedBox.shrink();
    }
    final provider = interactionReasonProvider((item.listingId, item.id));
    final rejected = item.status == InteractionStatus.rejected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ?status,
        ref
            .watch(provider)
            .when(
              loading: () => rejected
                  ? const LinearProgressIndicator()
                  : const SizedBox.shrink(),
              error: (e, _) => rejected
                  ? TextButton(
                      onPressed: () => ref.invalidate(provider),
                      child: Text(l.errorRetry),
                    )
                  : const SizedBox.shrink(),
              data: (reason) {
                final label = rejected
                    ? interactionRejectionLabel(l, reason)
                    : interactionReasonLabel(l, reason);
                if (label == null) {
                  return rejected
                      ? Text(l.reservationRejectedAuthor)
                      : const SizedBox.shrink();
                }
                return Text(label);
              },
            ),
      ],
    );
  }
}

/// Opens the history from a request or reservation row.
class TimelineButton extends StatelessWidget {
  const TimelineButton({required this.item, super.key});
  final InteractionOutput item;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: Key('timeline-open-${item.id}'),
    onPressed: () => context.push(
      interactionTimelinePath(item.listingId, item.id),
      extra: item.participantName,
    ),
    icon: const Icon(Icons.history),
    label: Text(context.l10n.timelineOpen),
  );
}

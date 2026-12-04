import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../calendar/presentation/add_to_calendar.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../disputes/application/disputes.dart';
import '../../disputes/presentation/dispute_labels.dart';
import '../../disputes/presentation/interaction_disputes.dart';
import '../../points/domain/points.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/qr_summary.dart';
import '../application/interaction_timeline.dart';
import '../application/listings.dart';
import '../application/meeting.dart';
import '../application/my_listings.dart';
import '../domain/help.dart';
import '../domain/purchase.dart';
import '../domain/skills.dart';
import 'interaction_widgets.dart';
import 'lesson_widgets.dart';
import 'listings_screens.dart';
import 'loan_widgets.dart';
import 'meeting_screen.dart';
import 'no_meeting_screen.dart';
import 'no_show_screen.dart';

/// Route of the history of interaction [interactionId] of listing [listingId].
String interactionTimelinePath(String listingId, String interactionId) =>
    '/listings/${Uri.encodeComponent(listingId)}/interactions/${Uri.encodeComponent(interactionId)}';

String timelineFailureMessage(AppLocalizations l, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(status: 403) => l.timelineForbidden,
      ProblemFailure(status: 404) => l.listingUnavailable,
      _ => apiFailureMessage(l, error),
    };

String? timelineReason(AppLocalizations l, String? reason) =>
    interactionReasonLabel(l, reason);

String timelineAction(AppLocalizations l, EventOutput event) =>
    switch (event.action) {
      'requested' || 'responded' => l.timelineRequested,
      'transition' => l.timelineTransition,
      'auto_rejected' => l.timelineAutoRejected,
      'stage_changed' => l.timelineStageChanged,
      'meeting_proposed' => l.timelineMeetingProposed,
      'meeting_scheduled' => l.timelineMeetingScheduled,
      'meeting_rescheduled' => l.timelineMeetingRescheduled,
      'payment_claimed' => l.purchasePaymentMarked,
      'payment_confirmed' => l.purchasePaymentApproved,
      'payment_rejected' => l.purchasePaymentDeclinedOwner,
      'loan_handed_over' => l.timelineLoanHandedOver,
      'loan_returned' => l.timelineLoanReturned,
      'loan_not_returned' => l.timelineLoanNotReturned,
      'dispute_opened' => l.disputeOpened,
      'dispute_resolved' => l.disputeDecided,
      'points_monthly_limit' => l.timelinePointsMonthlyLimit,
      'no_show_disputed' => l.disputeNoShowUnderReview,
      _ => l.timelineOther,
    };

String _status(AppLocalizations l, String status) =>
    interactionStatusLabel(l, InteractionStatus.fromJson(status));

/// History of one interaction for its author or participant. The server
/// checks access; a foreign interaction shows the refusal, never events.
class InteractionTimelineScreen extends ConsumerStatefulWidget {
  const InteractionTimelineScreen({
    required this.listingId,
    required this.interactionId,
    this.participantName,
    super.key,
  });

  final String listingId;
  final String interactionId;

  /// Known when opened from a request row; a direct link shows a role.
  final String? participantName;

  @override
  ConsumerState<InteractionTimelineScreen> createState() =>
      _InteractionTimelineScreenState();
}

class _InteractionTimelineScreenState
    extends ConsumerState<InteractionTimelineScreen> {
  bool loadingMore = false;
  String? moreError;

  InteractionTimelineProvider get _provider =>
      interactionTimelineProvider(widget.listingId, widget.interactionId);

  (String, String) get _ids => (widget.listingId, widget.interactionId);

  Future<void> _refresh() async {
    setState(() => moreError = null);
    ref
      ..invalidate(_provider)
      ..invalidate(meetingInteractionProvider(_ids))
      ..invalidate(listingProvider(widget.listingId))
      ..invalidate(interactionDisputesProvider(_ids))
      ..invalidate(pointsDisputeEligibilityProvider(_ids))
      ..invalidate(paymentDisputeStateProvider(widget.listingId));
    try {
      await ref.read(_provider.future);
    } on Object {
      // The provider state carries the failure; the screen shows it.
    }
  }

  Future<void> _more() async {
    setState(() {
      loadingMore = true;
      moreError = null;
    });
    try {
      await ref.read(_provider.notifier).more();
    } catch (error) {
      if (mounted) {
        setState(() => moreError = timelineFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final timeline = ref.watch(_provider);
    final listing = ref.watch(listingProvider(widget.listingId));
    final error = timeline.error ?? listing.error;
    final page = timeline.value;
    final item = listing.value;
    bool denied(Object? error) =>
        error != null &&
        switch (ApiFailure.from(error)) {
          ProblemFailure(status: 403 || 404) => true,
          _ => false,
        };
    final accessDenied = denied(timeline.error) || denied(listing.error);
    final canShow = !accessDenied && page != null && item != null;
    final online = ref.watch(networkStatusProvider);
    final saved = !online && !accessDenied && !canShow
        ? ref
              .watch(myParticipationProvider)
              .value
              ?.page
              .items
              .where(
                (entry) =>
                    entry.id == widget.interactionId &&
                    entry.listingId == widget.listingId,
              )
              .firstOrNull
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(l.timelineTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: CampusGeometry.readingWidth,
          ),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: CampusSpace.page,
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (!online)
                  SavedDataNotice(
                    area: canShow
                        ? 'snapshot:timeline/${widget.listingId}/${widget.interactionId}'
                        : 'my:participation',
                    showWithoutDate: false,
                  ),
                if (saved != null) ...[
                  Text(
                    saved.listing.title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(listingKindName(l, saved.listing.kind)),
                  InteractionStatusText(item: asInteraction(saved)),
                ],
                if (error != null && saved == null)
                  InlineNotice(
                    key: const Key('timeline-error'),
                    message: timelineFailureMessage(l, error),
                    tone: NoticeTone.error,
                    action: TextButton(
                      onPressed: _refresh,
                      child: Text(l.errorRetry),
                    ),
                  ),
                if (!canShow && error == null && saved == null)
                  const Center(child: CircularProgressIndicator()),
                if (canShow) ...[
                  _InteractionContext(
                    key: ValueKey(_ids),
                    listing: item,
                    interactionId: widget.interactionId,
                    refreshing:
                        timeline.isLoading ||
                        listing.isLoading ||
                        error != null,
                    history: [
                      if (timeline.isLoading) const LinearProgressIndicator(),
                      if (page.events.isEmpty)
                        InlineNotice(message: l.timelineEmpty)
                      else
                        SectionHeading(title: l.activityHistory),
                      for (final event in page.events)
                        TimelineEventTile(
                          key: ValueKey(event.id),
                          event: event,
                          listing: item,
                          participantName: widget.participantName,
                        ),
                      if (moreError != null)
                        InlineNotice(
                          message: moreError!,
                          tone: NoticeTone.error,
                        ),
                      if (online && page.nextPage != null)
                        BusyAction(
                          onPressed: _more,
                          label: l.listingsMore,
                          busy: loadingMore,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InteractionContext extends ConsumerWidget {
  const _InteractionContext({
    required this.listing,
    required this.interactionId,
    required this.refreshing,
    required this.history,
    super.key,
  });

  final ListingOutput listing;
  final String interactionId;
  final bool refreshing;
  final List<Widget> history;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ids = (listing.id, interactionId);
    final provider = meetingInteractionProvider(ids);
    final state = ref.watch(provider);
    final interaction = state.value;
    final me = ref.watch(myProfileProvider).value?.id;
    final isParticipant = me != null && me == interaction?.participantId;
    final authorized =
        !refreshing &&
        !state.isLoading &&
        !state.hasError &&
        me != null &&
        (isParticipant || me == listing.authorId);
    final error = state.error;
    final showActions =
        authorized && interaction?.status is InteractionStatusKnown;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            listing.title,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ),
        Text(listingKindName(l, listing.kind)),
        if (interaction != null && !state.hasError) ...[
          const SizedBox(height: CampusSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusLabel(
              data: StatusViewData(
                label: currentInteractionStatusLabel(l, ref, interaction),
              ),
            ),
          ),
          if (showActions) ...[
            if (listing.kind == skillKind &&
                interaction.status == InteractionStatus.pending)
              LessonOptionsCard(
                item: interaction,
                listing: listing,
                onChanged: () => ref.invalidate(provider),
              ),
            MeetingSummary(item: interaction, timezone: listing.cityTimezone),
          ],
        ],
        ...history,
        if (showActions && interaction != null) ...[
          LoanSummary(
            item: interaction,
            kind: listing.kind,
            timezone: listing.cityTimezone,
            city: listing.cityTimezone,
          ),
          NoMeetingSummary(item: interaction, kind: listing.kind),
          QrConfirmationSummary(item: interaction, kind: listing.kind),
          NoShowSummary(
            item: interaction,
            kind: listing.kind,
            timezone: listing.cityTimezone,
            city: listing.cityTimezone,
          ),
          InteractionDisputes(
            listing: listing,
            interactionId: interaction.id,
            completedService:
                (listing.kind == skillKind || listing.kind == helpKind) &&
                interaction.status == InteractionStatus.completed,
            isPurchaseParticipant:
                listing.kind == purchaseKind &&
                isParticipant &&
                (interaction.status == InteractionStatus.accepted ||
                    interaction.status == InteractionStatus.completed ||
                    interaction.status == InteractionStatus.noShow),
          ),
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              if (isParticipant && listing.authorId != me)
                ListingChatButton(
                  recipientId: listing.authorId,
                  listingId: listing.id,
                ),
              if (listing.kind == skillKind &&
                  listing.status != ListingStatus.hidden &&
                  meetingOf(interaction)?.scheduledAt != null)
                AddToCalendar(
                  listingId: listing.id,
                  interactionId: interaction.id,
                ),
              if (isParticipant && listing.kind != purchaseKind)
                ParticipantCancel(item: interaction),
            ],
          ),
        ],
        if (error != null && error is! MeetingUnavailable)
          InlineNotice(
            message: timelineFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: Text(l.errorRetry),
            ),
          ),
        TextButton(
          onPressed: () =>
              context.push('/listings/${Uri.encodeComponent(listing.id)}'),
          child: Text(l.offerOpenListing),
        ),
      ],
    );
  }
}

class TimelineEventTile extends ConsumerWidget {
  const TimelineEventTile({
    required this.event,
    required this.listing,
    this.participantName,
    super.key,
  });

  final EventOutput event;
  final ListingOutput listing;
  final String? participantName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final me = ref.watch(myProfileProvider).value?.id;
    final city = ref
        .watch(citiesProvider)
        .value
        ?.where((c) => c.id == listing.cityId)
        .firstOrNull
        ?.name;
    final system = event.actorId == null;
    final author = switch (event.actorId) {
      null => l.timelineSystem,
      final id when id == me => l.timelineYou,
      final id when id == listing.authorId => listing.authorName,
      _ => participantName ?? l.timelineParticipant,
    };
    final previous = event.previousStatus;
    final limited = event.action == 'points_monthly_limit';
    final reason = limited ? null : timelineReason(l, event.reason);
    final credited = event.details?['credited_units'];
    final reserved = event.details?['reserved_units'];
    return Card(
      margin: const EdgeInsets.only(bottom: CampusSpace.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
        child: TimelineEntry(
          icon: system ? Icons.settings_suggest_outlined : Icons.person_outline,
          title: timelineAction(l, event),
          detail:
              '$author · ${formatCityTime(event.createdAt, timezone: listing.cityTimezone, city: city ?? listing.cityTimezone, l10n: l, includeDate: true)}',
          trailing: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.action == 'no_show_disputed' ||
                        (event.action == 'dispute_opened' &&
                            event.status == 'no_show')
                    ? l.disputeNoShowUnderReview
                    : previous == null
                    ? _status(l, event.status)
                    : l.timelineStatusChange(
                        _status(l, previous),
                        _status(l, event.status),
                      ),
              ),
              if (reason != null) Text(l.timelineReason(reason)),
              if (limited && credited is int && reserved is int)
                Text(
                  l.timelinePointsCredited(
                    formatPoints(l, credited / 2),
                    formatPoints(l, reserved / 2),
                  ),
                ),
              if (event.action == 'dispute_resolved')
                for (final line in pointsDecisionDetails(l, event.details))
                  Text(line),
              if (event.details?['handover_confirmed_by_return'] == true)
                Text(l.timelineHandoverConfirmedByReturn),
              if (event.viaAssistant || event.offlineQr)
                Wrap(
                  spacing: CampusSpace.sm,
                  children: [
                    if (event.viaAssistant)
                      Chip(
                        key: Key('timeline-assistant-${event.id}'),
                        avatar: const Icon(
                          Icons.auto_awesome_outlined,
                          size: CampusSpace.md,
                        ),
                        label: Text(l.timelineViaAssistant),
                      ),
                    if (event.offlineQr)
                      Chip(
                        key: Key('timeline-qr-${event.id}'),
                        avatar: const Icon(
                          Icons.qr_code_2,
                          size: CampusSpace.md,
                        ),
                        label: Text(l.timelineOfflineQr),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

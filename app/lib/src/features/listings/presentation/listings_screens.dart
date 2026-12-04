import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/metadata.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../communities/community_screens.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../points/application/my_points.dart';
import '../../points/presentation/points_widgets.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/qr_summary.dart';
import '../../reviews/presentation/review_screen.dart';
import '../../translation/presentation/translatable_text.dart';
import '../application/help_actions.dart';
import '../application/listings.dart';
import '../domain/event.dart';
import '../domain/feed.dart';
import '../domain/help.dart';
import '../domain/loan.dart';
import '../domain/lost_and_found.dart';
import '../domain/purchase.dart';
import '../domain/skills.dart';
import 'cancellation.dart';
import 'collective_listing_screen.dart';
import 'components/food_publication_fields.dart';
import 'components/listing_translation.dart';
import 'components/listing_trust.dart';
import 'components/service_listing_layout.dart';
import 'create_listing_screen.dart';
import 'interaction_widgets.dart';
import 'item_listing_screen.dart';
import 'lesson_widgets.dart';
import 'listing_photos.dart';
import 'listing_share_button.dart';
import 'loan_widgets.dart';
import 'lost_and_found_screen.dart';
import 'meeting_screen.dart';
import 'my_screens.dart';
import 'no_meeting_screen.dart';
import 'no_show_screen.dart';
import 'purchase_screen.dart' show purchaseFailureMessage;
import 'service_listing_screen.dart';
import 'status_labels.dart';

export 'create_listing_screen.dart';
export 'status_labels.dart';

// Compatibility for existing callers.
String listingName(AppLocalizations l, ListingStatus s) =>
    listingStatusLabel(l, s);
String interactionName(AppLocalizations l, InteractionStatus s) =>
    interactionStatusLabel(l, s);

String scopeName(AppLocalizations l, Visibility scope) => switch (scope) {
  VisibilityKnown(value: VisibilityValue.university) => l.itemScopeUniversity,
  VisibilityKnown(value: VisibilityValue.city) => l.listingsCity,
  VisibilityKnown(value: VisibilityValue.faculty) => l.profileFaculty,
  VisibilityKnown(value: VisibilityValue.dormitory) => l.profileDormitory,
  _ => l.listingStatusUnknown,
};

/// Mutations keep the current page visible and explain Problem Details locally.
class ListingAction extends ConsumerStatefulWidget {
  const ListingAction({
    required this.label,
    required this.run,
    this.after,
    this.failureMessage = listingFailureMessage,
    this.enabled = true,
    this.buttonKey,
    super.key,
  });
  final String label;
  final bool enabled;
  final Key? buttonKey;
  final Future<void> Function() run;
  final VoidCallback? after;
  final String Function(AppLocalizations, Object) failureMessage;
  @override
  ConsumerState<ListingAction> createState() => _ListingActionState();
}

class _ListingActionState extends ConsumerState<ListingAction> {
  bool busy = false;
  String? error;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (error != null) Text(error!, key: const Key('listing-error')),
      FilledButton(
        key: widget.buttonKey,
        onPressed: busy || !widget.enabled || !ref.watch(networkStatusProvider)
            ? null
            : () async {
                if (!ref.read(networkStatusProvider)) return;
                setState(() {
                  busy = true;
                  error = null;
                });
                try {
                  await widget.run();
                  if (!mounted) return;
                  refreshListings(ref);
                  widget.after?.call();
                } on InvalidListingForm {
                  // Field validators already explain what to fix.
                } on CancellationDismissed {
                  // The user kept the interaction.
                } catch (e) {
                  if (mounted) {
                    setState(
                      () => error = widget.failureMessage(context.l10n, e),
                    );
                  }
                } finally {
                  if (mounted) setState(() => busy = false);
                }
              },
        child: Text(widget.label),
      ),
    ],
  );
}

class ListingTile extends ConsumerWidget {
  const ListingTile({required this.item, super.key});
  final ListingOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final publication = item.kind == 'publication';
    final event = usesEventSignup(item.kind);
    final help = isHelpRequest(item);
    final purchase = isPurchase(item);
    final notice = item.lostAndFoundDetails;
    final loan = item.kind == loanKind;
    final seats = eventSeatsText(l, item.remainingPlaces);
    final skill = isSkillListing(item);
    final direction = skillDirectionOf(item);
    final kind = publication
        ? l.listingKindPublication
        : skill
        ? l.listingKindSkill
        : event
        ? listingKindName(l, item.kind)
        : help
        ? l.listingKindHelp
        : purchase
        ? l.listingKindPurchase
        : loan
        ? l.listingKindLoan
        : notice != null
        ? lostAndFoundDirectionLabel(l, notice.direction)
        : listingName(l, item.status);
    return Column(
      children: [
        ListTile(
          leading: ListingThumbnail(listing: item),
          title: Text(listingDisplayTitle(l, item)),
          subtitle: Text(
            [
              item.authorName,
              kind,
              if (purchase) purchaseCollectedLabel(l, item),
              if (loan && item.loanDays != null)
                l.loanPeriodShort(item.loanDays!),
              if (event && seats.isNotEmpty) seats,
              if (direction != null) skillDirectionLabel(l, direction),
            ].join(' · '),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPinnedAt(item, clock.now()))
                Icon(Icons.push_pin, size: 18, semanticLabel: l.feedPinned),
              FavoriteButton(listing: item),
            ],
          ),
          onTap: () => context.push('/listings/${item.id}'),
        ),
        if (item.authorId == ref.watch(myProfileProvider).value?.id &&
            (item.status == ListingStatus.draft ||
                item.status == ListingStatus.expired))
          ListingOwnerActions(item: item),
      ],
    );
  }
}

class ListingScreen extends ConsumerWidget {
  const ListingScreen({required this.id, super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) => SavedDataView(
    area: 'snapshot:listing/$id',
    child: _buildListing(context, ref),
  );

  Widget _buildListing(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final listing = ref.watch(listingProvider(id));
    if (listing.value case final item?
        when item.lostAndFoundDetails != null &&
            !listingAccessLost(listing.error)) {
      return LostAndFoundScreen(
        key: ValueKey(item.id),
        listing: item,
        notice: item.lostAndFoundDetails!,
        fresh: !listing.isLoading && !listing.hasError,
        loadError: listing.error,
      );
    }
    if (listing.value case final item?
        when (isSkillListing(item) || isHelpRequest(item)) &&
            !listingAccessLost(listing.error)) {
      return ServiceListingScreen(
        key: ValueKey(item.id),
        listing: item,
        loadError: listing.error,
        refreshing: listing.isLoading,
      );
    }
    if (listing.value case final item?
        when isItemListing(item) && !listingAccessLost(listing.error)) {
      return ItemListingScreen(
        key: ValueKey(item.id),
        item: item,
        fresh: !listing.isLoading && !listing.hasError,
        loadError: listing.error,
      );
    }
    if (listing.value case final item?
        when (usesEventSignup(item.kind) ||
                item.kind == 'publication' ||
                isPurchase(item)) &&
            !listingAccessLost(listing.error)) {
      return CollectiveListingScreen(key: ValueKey(item.id), listing: listing);
    }
    return Scaffold(
      appBar: AppBar(
        leading: listingBackButton(context),
        title: Text(l.listingDetails),
        actions: [
          if (listing.asData?.value case final item?
              when ListingShareButton.available(item))
            ListingShareButton(listing: item),
          if (listing.asData?.value case final item?
              when user != null &&
                  item.authorId != user.id &&
                  item.status != ListingStatus.hidden &&
                  item.status != ListingStatus.draft)
            ReportContentButton(
              type: ComplaintTargetType.listing,
              id: item.id,
              subject: item.title,
            ),
        ],
      ),
      body: listing.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(listingFailureMessage(l, e)),
              TextButton(
                onPressed: () => ref.invalidate(listingProvider(id)),
                child: Text(l.errorRetry),
              ),
            ],
          ),
        ),
        data: (item) => ListView(
          padding: CampusSpace.page,
          children: [
            ListingGallery(id: id),
            Row(
              children: [
                Expanded(
                  child: TranslatableText(
                    original: item.title,
                    objectId: listingTranslationId(item),
                    source: TranslationSource.listingTitle,
                    buildText: (context, text) => Text(
                      text,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                ),
                FavoriteButton(listing: item),
              ],
            ),
            Row(
              children: [
                Expanded(child: Text(l.listingAuthor(item.authorName))),
                if (user != null && item.authorId != user.id) ...[
                  ListingAuthorReviewsButton(authorId: item.authorId),
                  ListingChatButton(recipientId: item.authorId, listingId: id),
                ],
              ],
            ),
            if (item.clubPageId case final pageId?)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ClubListingLink(pageId: pageId),
              ),
            Text(listingName(l, item.status)),
            TranslatableText(
              original: item.description,
              objectId: listingTranslationId(item),
              source: TranslationSource.listingDescription,
            ),
            ListingTrustRequirements(listing: item),
            if (item.hiddenReason case final reason?)
              Text(l.listingHiddenReason(reason)),
            if (user != null && item.authorId == user.id) ...[
              if (listingCanBeCancelled(item))
                CancelListingAction(
                  item: item,
                  after: () => ScaffoldMessenger.maybeOf(
                    context,
                  )?.showSnackBar(SnackBar(content: Text(l.listingCancelled))),
                ),
              ListingOwnerActions(item: item),
            ],
          ],
        ),
      ),
    );
  }
}

class InvalidListingForm implements Exception {
  const InvalidListingForm();
}

class ReservationTile extends ConsumerWidget {
  const ReservationTile({
    required this.item,
    this.onListing = false,
    this.styledStatus = false,
    this.allowChanges = true,
    super.key,
  });
  final bool onListing;
  final bool styledStatus;
  final bool allowChanges;
  final InteractionOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = ref.watch(listingProvider(item.listingId));
    return Column(
      crossAxisAlignment: onListing
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (onListing)
          InteractionStatusText(item: item, asLabel: styledStatus)
        else
          ListTile(
            title: Text(switch (listing.value) {
              final value? => listingDisplayTitle(context.l10n, value),
              null => context.l10n.listingDetails,
            }),
            subtitle: InteractionStatusText(item: item),
            onTap: () => context.push('/listings/${item.listingId}'),
          ),
        TimelineButton(item: item),
        if (listing.value case final value?)
          MeetingSummary(
            item: item,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
          ),
        if (listing.value case final value?)
          NoMeetingSummary(item: item, kind: value.kind),
        if (listing.value case final value?)
          QrConfirmationSummary(item: item, kind: value.kind),
        if (listing.value case final value?)
          NoShowSummary(
            item: item,
            kind: value.kind,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
            otherName: value.authorName,
          ),
        if (listing.value case final value?)
          LoanSummary(
            item: item,
            kind: value.kind,
            timezone: value.cityTimezone,
            city: value.cityTimezone,
          ),
        if (listing.value case final value?)
          ReviewSummary(
            item: item,
            kind: value.kind,
            authorId: value.authorId,
            eventEndsAt: value.eventEndsAt,
          ),
        if (allowChanges) ParticipantCancel(item: item),
      ],
    );
  }
}

/// Lets the participant withdraw a pending or accepted interaction.
class ParticipantCancel extends ConsumerWidget {
  const ParticipantCancel({required this.item, super.key});
  final InteractionOutput item;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (item.participantId != ref.watch(myProfileProvider).value?.id ||
        (item.status != InteractionStatus.pending &&
            item.status != InteractionStatus.accepted)) {
      return const SizedBox.shrink();
    }
    return ListingAction(
      label: context.l10n.reservationCancel,
      run: () async {
        final reason = await participantCancellationReason(
          context,
          ref,
          listingId: item.listingId,
          interactionId: item.id,
        );
        if (!context.mounted || !ref.read(networkStatusProvider)) return;
        await ref
            .read(campusApiProvider)
            .listings
            .transitionInteraction(
              listingId: item.listingId,
              interactionId: item.id,
              body: TransitionInput(
                status: InteractionStatus.cancelled,
                reason: reason,
              ),
            );
      },
    );
  }
}

class IncomingList extends ConsumerStatefulWidget {
  const IncomingList({required this.id, this.allowChanges = true, super.key});
  final String id;
  final bool allowChanges;
  @override
  ConsumerState<IncomingList> createState() => _IncomingListState();
}

class _IncomingListState extends ConsumerState<IncomingList> {
  String? cursor;
  ({String id, InteractionStatus status})? _decision;
  Object? _decisionError;
  final _selectionKeys = MutationKeys();

  Future<void> _decideHelp(
    InteractionOutput response,
    InteractionStatus status,
  ) async {
    if (_decision != null) return;
    setState(() {
      _decision = (id: response.id, status: status);
      _decisionError = null;
    });
    try {
      final intent = '${response.id}:${status.toJson()}';
      final notice = ref
          .read(listingProvider(widget.id))
          .value
          ?.lostAndFoundDetails;
      await decideHelpResponse(
        ref,
        response,
        status,
        options: notice == null
            ? null
            : Options(
                headers: {idempotencyKeyHeader: _selectionKeys.of(intent)},
              ),
      );
      _selectionKeys.done(intent);
      if (!mounted) return;
      refreshListings(ref);
      if (status == InteractionStatus.accepted) {
        if (notice == null) ref.invalidate(myPointsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              notice == null
                  ? context.l10n.helpSelected
                  : context.l10n.lostFoundSelected,
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (mounted) setState(() => _decisionError = error);
    } finally {
      if (mounted) setState(() => _decision = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listingState = ref.watch(listingProvider(widget.id));
    final listing = listingState.value;
    final skill = listing != null && isSkillListing(listing);
    final help = listing != null && isHelpRequest(listing);
    final notice = listing?.lostAndFoundDetails;
    final reserveSelection = listing != null && usesReserveSelection(listing);
    final itemListing = listing != null && isItemListing(listing);
    final decisionError = _decisionError;
    final conflict = decisionError != null && isHelpConflict(decisionError);
    final incoming = ref.watch(incomingProvider(widget.id, cursor));
    final selectionReady =
        !listingState.isLoading &&
        !listingState.hasError &&
        !incoming.isLoading &&
        !incoming.hasError &&
        !conflict &&
        _decision == null;
    return incoming.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Column(
        children: [
          Text(apiFailureMessage(l, e)),
          TextButton(
            onPressed: () =>
                ref.invalidate(incomingProvider(widget.id, cursor)),
            child: Text(l.errorRetry),
          ),
        ],
      ),
      data: (page) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reserveSelection || skill)
            SectionHeading(
              title: notice != null
                  ? l.lostFoundResponses
                  : help
                  ? l.helpIncoming
                  : l.skillViewLessons,
            )
          else
            Text(
              l.listingIncoming,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          if (decisionError != null)
            InlineNotice(
              key: const Key('help-decision-error'),
              message: notice != null
                  ? lostAndFoundFailureMessage(l, decisionError)
                  : conflict
                  ? l.helpSelectionConflict
                  : helpFailureMessage(l, decisionError),
              tone: conflict ? NoticeTone.warning : NoticeTone.error,
              action: conflict
                  ? TextButton(
                      onPressed: () {
                        setState(() => _decisionError = null);
                        refreshListings(ref);
                      },
                      child: Text(
                        notice == null ? l.helpRefreshRequest : l.errorRetry,
                      ),
                    )
                  : null,
            ),
          if (page.items.isEmpty)
            Text(
              notice != null
                  ? l.lostFoundNoResponses
                  : help
                  ? l.helpNoResponses
                  : skill
                  ? l.skillNoLessons
                  : l.listingsEmpty,
            ),
          if (help &&
              listing.status == ListingStatus.active &&
              page.items.any(
                (item) => item.status == InteractionStatus.pending,
              ))
            Padding(
              padding: const EdgeInsets.only(bottom: CampusSpace.sm),
              child: InlineNotice(message: l.helpResponseSelectionHint),
            ),
          for (final item in [
            if (reserveSelection) ...[
              ...page.items.where(helpIsExecutor),
              ...page.items.where((item) => !helpIsExecutor(item)),
            ] else
              ...page.items,
          ])
            _incomingRow(
              item.id,
              styled: reserveSelection || skill || itemListing,
              children: [
                Text(item.participantName),
                if (item.claimDescription case final claim?) Text(claim),
                if (notice != null &&
                    (item.status == InteractionStatus.pending ||
                        item.status == InteractionStatus.accepted))
                  ListingChatButton(
                    recipientId: item.participantId,
                    listingId: item.listingId,
                    interactionId: item.id,
                  ),
                if (item.applicantTrust case final trust?)
                  ApplicantTrustSummary(trust: trust),
                InteractionStatusText(item: item, asLabel: itemListing),
                if (reserveSelection && helpIsExecutor(item))
                  StatusLabel(
                    data: StatusViewData(
                      label: notice == null
                          ? l.helpExecutor
                          : l.lostFoundSelected,
                      tone: NoticeTone.success,
                    ),
                    key: Key('help-executor-${item.id}'),
                  ),
                if (reserveSelection && helpIsReserve(listing, item))
                  StatusLabel(
                    data: StatusViewData(
                      label: notice == null
                          ? l.helpReserve
                          : l.lostFoundReserve,
                    ),
                    key: Key('help-reserve-${item.id}'),
                  ),
                TimelineButton(item: item),
                if (listing != null)
                  MeetingSummary(
                    item: item,
                    timezone: listing.cityTimezone,
                    city: listing.cityTimezone,
                  ),
                if (listing != null)
                  NoMeetingSummary(item: item, kind: listing.kind),
                if (listing != null)
                  QrConfirmationSummary(item: item, kind: listing.kind),
                if (listing != null)
                  NoShowSummary(
                    item: item,
                    kind: listing.kind,
                    timezone: listing.cityTimezone,
                    city: listing.cityTimezone,
                    otherName: item.participantName,
                  ),
                if (listing != null)
                  LoanSummary(
                    item: item,
                    kind: listing.kind,
                    timezone: listing.cityTimezone,
                    city: listing.cityTimezone,
                  ),
                if (listing != null)
                  ReviewSummary(
                    item: item,
                    kind: listing.kind,
                    authorId: listing.authorId,
                    eventEndsAt: listing.eventEndsAt,
                  ),
                if (listing != null && skill)
                  LessonOptionsCard(item: item, listing: listing),
                if (listing != null && skill)
                  LessonRepeatButton(item: item, listing: listing),
                if (widget.allowChanges &&
                    item.status == InteractionStatus.pending &&
                    (listing == null ||
                        !(reserveSelection || skill) ||
                        listing.status == ListingStatus.active ||
                        listing.status == ListingStatus.busy))
                  if (reserveSelection)
                    Wrap(
                      spacing: CampusSpace.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (listing.pointsDurationMinutes case final minutes?
                            when listing.status == ListingStatus.active)
                          PointsSelectionNotice(minutes: minutes, payer: true),
                        if (listing.status == ListingStatus.active)
                          BusyAction(
                            key: Key(
                              '${notice == null ? 'help' : 'lost-found'}-select-${item.id}',
                            ),
                            label: notice == null
                                ? l.helpSelectExecutor
                                : notice.direction ==
                                      LostAndFoundDirection.found
                                ? l.lostFoundSelectOwner
                                : l.lostFoundAcceptFinder,
                            busy:
                                _decision ==
                                (
                                  id: item.id,
                                  status: InteractionStatus.accepted,
                                ),
                            onPressed: selectionReady
                                ? () => _decideHelp(
                                    item,
                                    InteractionStatus.accepted,
                                  )
                                : null,
                          ),
                        TextButton(
                          key: Key(
                            '${notice == null ? 'help' : 'lost-found'}-reject-${item.id}',
                          ),
                          onPressed: selectionReady
                              ? () => _decideHelp(
                                  item,
                                  InteractionStatus.rejected,
                                )
                              : null,
                          child: Text(
                            notice == null
                                ? l.reservationReject
                                : l.lostFoundReject,
                          ),
                        ),
                      ],
                    )
                  else
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final status in [
                          if (!skill) InteractionStatus.accepted,
                          InteractionStatus.rejected,
                        ])
                          ListingAction(
                            label: status == InteractionStatus.accepted
                                ? l.reservationAccept
                                : l.reservationReject,
                            run: () async {
                              await ref
                                  .read(campusApiProvider)
                                  .listings
                                  .transitionInteraction(
                                    listingId: widget.id,
                                    interactionId: item.id,
                                    body: TransitionInput(status: status),
                                  );
                            },
                          ),
                      ],
                    ),
              ],
            ),
          if (page.nextPage != null)
            TextButton(
              onPressed: () => setState(() => cursor = page.nextPage),
              child: Text(l.listingsMore),
            ),
          if (cursor != null)
            TextButton(
              onPressed: () => setState(() => cursor = null),
              child: Text(l.listingsFirst),
            ),
        ],
      ),
    );
  }

  Widget _incomingRow(
    String id, {
    required bool styled,
    required List<Widget> children,
  }) => styled
      ? ListingDetailCard(key: ValueKey(id), children: children)
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        );
}

/// Cancels an own listing after showing the reason requirement and, when
/// accepted interactions exist, a dialog with a required explanation.
class CancelListingAction extends ConsumerStatefulWidget {
  const CancelListingAction({required this.item, this.after, super.key});

  final ListingOutput item;
  final VoidCallback? after;

  @override
  ConsumerState<CancelListingAction> createState() =>
      _CancelListingActionState();
}

class _CancelListingActionState extends ConsumerState<CancelListingAction> {
  final _keys = MutationKeys();
  CancelListingInput? _pending;
  String _reason = '';
  bool busy = false;
  String? error;

  Future<void> _cancel() async {
    if (!ref.read(networkStatusProvider)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(campusApiProvider).listings;
      final id = widget.item.id;
      if (_pending == null) {
        final preview = await api.listingCancellationPreview(listingId: id);
        if (!mounted) return;
        if (!preview.canCancel) {
          setState(() => error = context.l10n.listingTransitionConflict);
          return;
        }
        final cancellation = await showListingCancellationDialog(
          context,
          preview: preview,
          initialReason: _reason,
        );
        if (cancellation == null ||
            !mounted ||
            !ref.read(networkStatusProvider)) {
          return;
        }
        _reason = cancellation.reason;
        _pending = CancelListingInput(
          reason: _reason.isEmpty ? null : _reason,
          refundsConfirmed: preview.refundsRequired
              ? cancellation.refundsConfirmed
              : null,
        );
      }
      final body = _pending!;
      final intent = '${body.refundsConfirmed}:${body.reason}';
      await api.cancelListing(
        listingId: id,
        body: body,
        options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
      );
      _keys.done(intent);
      if (!mounted) return;
      _pending = null;
      refreshListings(ref);
      widget.after?.call();
    } on Object catch (failure) {
      if (ApiFailure.from(failure) is! NetworkFailure) _pending = null;
      if (mounted) {
        setState(
          () => error = isPurchase(widget.item)
              ? purchaseFailureMessage(context.l10n, failure)
              : listingFailureMessage(context.l10n, failure),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (error != null) Text(error!, key: const Key('listing-cancel-error')),
      FilledButton(
        key: const Key('listing-cancel'),
        onPressed: busy || !ref.watch(networkStatusProvider) ? null : _cancel,
        child: Text(
          _pending == null
              ? context.l10n.listingCancel
              : context.l10n.errorRetry,
        ),
      ),
    ],
  );
}

class ListingOwnerActions extends ConsumerWidget {
  const ListingOwnerActions({
    required this.item,
    this.hideUnavailable = false,
    super.key,
  });
  final ListingOutput item;
  final bool hideUnavailable;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final kind = affiliationKind(item.visibility);
    final user = ref.watch(myProfileProvider).value;
    final scopeConfirmed = kind == null || user?.confirmedAreaId(kind) != null;
    final canPublish =
        scopeConfirmed &&
        (!hideUnavailable ||
            (item.visibility != Visibility.university &&
                (user?.accountType == UserOutputAccountType.student ||
                    (user?.accountType == UserOutputAccountType.employee &&
                        item.audience == Audience.community))));
    final draft = item.status == ListingStatus.draft;
    final canRepublish = draft || item.status == ListingStatus.expired;
    final foodLimit = item.isFood && canRepublish
        ? ref
              .watch(listingCategoriesProvider)
              .value
              ?.where((category) => category.id == item.categoryId)
              .firstOrNull
              ?.foodLifetimeMinutes
        : null;
    final editExchange =
        item.kind == 'exchange' &&
        (item.status == ListingStatus.active ||
            item.status == ListingStatus.busy) &&
        item.expiresAt?.isAfter(clock.now()) == true;

    return Wrap(
      spacing: 8,
      children: [
        if (draft || editExchange)
          TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    CreateListingScreen(initial: item, kind: item.kind),
              ),
            ),
            child: Text(draft ? l.listingEditDraft : l.itemEditorEdit),
          ),
        if (canRepublish && (!hideUnavailable || canPublish))
          ListingAction(
            enabled: canPublish && (!item.isFood || foodLimit != null),
            label: item.status == ListingStatus.draft
                ? l.listingPublish
                : l.listingRepublish,
            run: () async {
              final FoodPublicationInput? body;
              if (foodLimit != null) {
                body = await confirmFoodPublication(
                  context,
                  maxMinutes: foodLimit,
                  label: draft ? l.listingPublish : l.listingRepublish,
                );
                if (body == null || !context.mounted) {
                  throw const CancellationDismissed();
                }
              } else {
                body = null;
              }
              await ref
                  .read(campusApiProvider)
                  .listings
                  .publishListing(listingId: item.id, body: body);
            },
          ),
        if (!isSkillListing(item) &&
            !item.isFood &&
            (item.status == ListingStatus.active ||
                item.status == ListingStatus.busy))
          ListingAction(
            label: l.listingExtend,
            after: () =>
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.listingExtended))),
            run: () async {
              await ref
                  .read(campusApiProvider)
                  .listings
                  .extendListing(listingId: item.id);
            },
          ),
      ],
    );
  }
}

String listingFailureMessage(
  AppLocalizations l,
  Object error,
) => switch (ApiFailure.from(error)) {
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingConflict),
  ) =>
    l.listingTransitionConflict,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingCancelReasonRequired),
  ) =>
    l.listingCancelReasonMissing,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingCancelReasonInvalid),
  ) =>
    l.listingCancelReasonInvalid,
  ProblemFailure(status: 403 || 404) => l.listingUnavailable,
  _ => apiFailureMessage(l, error),
};

class ListingParticipation extends ConsumerWidget {
  const ListingParticipation({
    required this.id,
    required this.allowChanges,
    super.key,
  });
  final String id;
  final bool allowChanges;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(listingParticipationProvider(id))
      .when(
        loading: () => const LinearProgressIndicator(),
        error: (e, _) => Column(
          children: [
            Text(listingFailureMessage(context.l10n, e)),
            TextButton(
              onPressed: () => ref.invalidate(listingParticipationProvider(id)),
              child: Text(context.l10n.errorRetry),
            ),
          ],
        ),
        data: (items) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in items)
              ListingDetailCard(
                key: ValueKey(item.id),
                children: [
                  ReservationTile(
                    item: item,
                    onListing: true,
                    styledStatus: true,
                    allowChanges: allowChanges,
                  ),
                ],
              ),
          ],
        ),
      );
}

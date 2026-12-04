import 'dart:async';

import 'package:clock/clock.dart';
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
import '../application/listings.dart';
import '../application/my_listings.dart';
import '../application/waitlist.dart';
import 'cancellation.dart';
import 'components/task_card.dart';
import 'interaction_timeline_screen.dart';

/// Explains the queue and offer conflicts of the server (Problem Details).
String waitlistFailureMessage(
  AppLocalizations l,
  Object error,
) => switch (ApiFailure.from(error)) {
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingWaitlistFree),
  ) =>
    l.waitlistFree,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingWaitlistDuplicate),
  ) =>
    l.waitlistDuplicate,
  ProblemFailure(
    code: ProblemCodeKnown(
      value: ProblemCodeValue.listingWaitlistParticipating,
    ),
  ) =>
    l.waitlistParticipating,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingWaitlistUnavailable),
  ) =>
    l.waitlistUnavailable,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingOfferPending),
  ) =>
    l.waitlistOfferPending,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingOfferMissing),
  ) =>
    l.waitlistOfferMissing,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingOfferExpired),
  ) =>
    l.waitlistOfferExpired,
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingConflict),
  ) =>
    l.listingTransitionConflict,
  _ => apiFailureMessage(l, error),
};

/// A queue action that keeps the card visible and explains a failure locally.
class WaitlistAction extends ConsumerStatefulWidget {
  const WaitlistAction({
    required this.label,
    required this.run,
    this.buttonKey,
    this.filled = true,
    this.enabled = true,
    this.after,
    this.failureMessage,
    super.key,
  });

  final String label;
  final Future<void> Function() run;
  final Key? buttonKey;
  final bool filled;
  final bool enabled;
  final VoidCallback? after;
  final String Function(AppLocalizations, Object)? failureMessage;

  @override
  ConsumerState<WaitlistAction> createState() => _WaitlistActionState();
}

class _WaitlistActionState extends ConsumerState<WaitlistAction> {
  bool busy = false;
  String? error;

  Future<void> _run() async {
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
    } on CancellationDismissed {
      // The user kept the interaction.
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => error = (widget.failureMessage ?? waitlistFailureMessage)(
            context.l10n,
            e,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed =
        busy || !widget.enabled || !ref.watch(networkStatusProvider)
        ? null
        : _run;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (error != null) Text(error!, key: const Key('waitlist-error')),
        if (widget.filled)
          FilledButton(
            key: widget.buttonKey,
            onPressed: onPressed,
            child: Text(widget.label),
          )
        else
          TextButton(
            key: widget.buttonKey,
            onPressed: onPressed,
            child: Text(widget.label),
          ),
      ],
    );
  }
}

/// The own place in the queue, its leave action and an explicit refresh.
///
/// The listing card and "Мои" both show it; the position changes when somebody
/// ahead leaves, and the server sends no event for that.
class WaitlistQueueControls extends ConsumerWidget {
  const WaitlistQueueControls({
    required this.entry,
    this.showPosition = true,
    this.allowChanges = true,
    super.key,
  });

  final WaitlistEntryOutput entry;
  final bool showPosition;
  final bool allowChanges;

  void _refresh(WidgetRef ref) {
    ref
      ..invalidate(myWaitlistEntryProvider(entry.listingId))
      ..invalidate(myWaitlistProvider)
      ..invalidate(listingProvider(entry.listingId));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final position = entry.position;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showPosition && position != null)
          Text(
            l.waitlistPosition(position),
            key: Key('waitlist-position-${entry.listingId}'),
          ),
        if (allowChanges)
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              WaitlistAction(
                label: l.waitlistLeave,
                buttonKey: Key('waitlist-leave-${entry.listingId}'),
                filled: false,
                run: () async {
                  await ref
                      .read(campusApiProvider)
                      .listings
                      .leaveListingWaitlist(listingId: entry.listingId);
                },
              ),
              TextButton(
                key: Key('waitlist-refresh-${entry.listingId}'),
                onPressed: () => _refresh(ref),
                child: Text(l.waitlistRefresh),
              ),
            ],
          ),
      ],
    );
  }
}

/// The place offered to the user: the server timer, confirm and decline.
///
/// The countdown is measured from the expiry instant the server set, so it
/// continues correctly whenever the card is rebuilt, and the confirm button is
/// removed as soon as that instant passes.
class PlaceOfferCard extends ConsumerStatefulWidget {
  const PlaceOfferCard({
    required this.entry,
    this.title,
    this.allowChanges = true,
    this.now,
    this.offerHint,
    this.onAccepted,
    this.onDeclined,
    super.key,
  });

  final WaitlistEntryOutput entry;

  /// Listing title when the caller already has it.
  final String? title;
  final bool allowChanges;

  /// Current instant; tests pass a controllable clock.
  final DateTime Function()? now;

  final String? offerHint;
  final VoidCallback? onAccepted;
  final VoidCallback? onDeclined;

  @override
  ConsumerState<PlaceOfferCard> createState() => _PlaceOfferCardState();
}

class _PlaceOfferCardState extends ConsumerState<PlaceOfferCard> {
  Timer? ticker;
  bool busy = false;
  String? error;
  bool _trustRejected = false;
  bool _offerStale = false;

  DateTime get _now => (widget.now ?? clock.now)();

  Duration get _remaining => offerRemaining(widget.entry, _now);

  bool get _expired => _remaining == Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startTicker();
  }

  @override
  void didUpdateWidget(PlaceOfferCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.offerRevision != widget.entry.offerRevision) {
      error = null;
      _trustRejected = false;
      _offerStale = false;
    }
    if (oldWidget.entry.status != widget.entry.status ||
        oldWidget.entry.offerExpiresAt != widget.entry.offerExpiresAt) {
      _startTicker();
    }
  }

  void _startTicker() {
    ticker?.cancel();
    if (_expired || !TickerMode.valuesOf(context).enabled) return;
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (_expired) ticker?.cancel();
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      error = null;
      _trustRejected = false;
      _offerStale = false;
    });
    ref
      ..invalidate(myWaitlistEntryProvider(widget.entry.listingId))
      ..invalidate(
        waitlistEntryByIdProvider((widget.entry.listingId, widget.entry.id)),
      )
      ..invalidate(myWaitlistProvider)
      ..invalidate(listingProvider(widget.entry.listingId));
  }

  Future<void> _run(
    Future<String> Function() action,
    VoidCallback? done,
  ) async {
    if (_expired) {
      setState(() {});
      return;
    }
    if (busy || !widget.allowChanges || !ref.read(networkStatusProvider)) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final message = await action();
      if (!mounted) return;
      refreshListings(ref);
      if (done != null) {
        done();
      } else {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(message)));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          error = waitlistFailureMessage(context.l10n, e);
          switch (ApiFailure.from(e)) {
            case ProblemFailure(
              code: ProblemCodeKnown(value: ProblemCodeValue.trustThreshold),
            ):
              _trustRejected = true;
            case ProblemFailure(
              code: ProblemCodeKnown(
                value: ProblemCodeValue.listingOfferMissing ||
                    ProblemCodeValue.listingOfferExpired,
              ),
            ):
              _offerStale = true;
            default:
              break;
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final position = widget.entry.position;
    final revision = widget.entry.offerRevision;
    final reply = revision == null
        ? null
        : WaitlistOfferReply(entryId: widget.entry.id, offerRevision: revision);
    final online = ref.watch(networkStatusProvider);
    final listingId = widget.entry.listingId;
    return Card(
      key: Key('place-offer-$listingId'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: CampusSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.title case final title?)
              Text(title, style: Theme.of(context).textTheme.titleLarge),
            if (position != null) Text(l.waitlistPosition(position)),
            const SizedBox(height: CampusSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusLabel(
                key: Key(
                  _expired
                      ? 'offer-expired-$listingId'
                      : 'offer-countdown-$listingId',
                ),
                data: StatusViewData(
                  label: _expired
                      ? l.offerExpired
                      : l.offerCountdown(formatOfferCountdown(_remaining)),
                  tone: NoticeTone.warning,
                ),
              ),
            ),
            if (!_expired) ...[
              const SizedBox(height: CampusSpace.sm),
              if (widget.entry.offerUnits case final offered?)
                Text(
                  l.purchaseQueueOffer(offered, widget.entry.units ?? offered),
                )
              else
                Text(widget.offerHint ?? l.activityOfferHint),
            ],
            if (error != null)
              InlineNotice(
                key: Key('offer-error-$listingId'),
                message: error!,
                tone: NoticeTone.error,
              ),
            if (!online && !_expired)
              InlineNotice(
                message: l.activityOfferOffline,
                tone: NoticeTone.warning,
              ),
            const SizedBox(height: CampusSpace.sm),
            if (_expired || _trustRejected || _offerStale)
              TextButton(
                key: Key('offer-refresh-$listingId'),
                onPressed: _refresh,
                child: Text(l.waitlistRefresh),
              ),
            if (!_expired &&
                !_offerStale &&
                widget.allowChanges &&
                reply != null) ...[
              if (!_trustRejected)
                BusyAction(
                  key: Key('offer-accept-$listingId'),
                  label: l.offerAccept,
                  busy: busy,
                  onPressed: !online
                      ? null
                      : () => _run(() async {
                          final interaction = await ref
                              .read(campusApiProvider)
                              .listings
                              .acceptPlaceOffer(
                                listingId: listingId,
                                body: reply,
                              );
                          if (interaction.status !=
                              InteractionStatus.accepted) {
                            return l.offerConfirmed;
                          }
                          return widget.entry.offerUnits != null
                              ? l.purchaseShareJoined
                              : l.activityOfferClaimed;
                        }, widget.onAccepted),
                ),
              OutlinedButton(
                key: Key('offer-decline-$listingId'),
                onPressed: busy || !online
                    ? null
                    : () => _run(() async {
                        await ref
                            .read(campusApiProvider)
                            .listings
                            .declinePlaceOffer(
                              listingId: listingId,
                              body: reply,
                            );
                        return l.offerDeclined;
                      }, widget.onDeclined),
                child: Text(l.offerDecline),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One active queue row of "Мои": its listing, place and actions; an offer
/// keeps the countdown card instead.
class WaitlistEntryTile extends ConsumerWidget {
  const WaitlistEntryTile({required this.entry, super.key});

  final WaitlistEntryOutput entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final listing = ref.watch(listingProvider(entry.listingId));
    final title = listing.value?.title ?? l.listingDetails;
    if (entry.status == WaitlistStatus.offered) {
      return PlaceOfferCard(entry: entry, title: title);
    }
    final status = switch (entry.status) {
      WaitlistStatusKnown(value: WaitlistStatusValue.waiting) =>
        switch (entry.position) {
          final int position => l.waitlistPosition(position),
          null => l.waitlistWaiting,
        },
      WaitlistStatusKnown(value: WaitlistStatusValue.claimed) =>
        l.activityOfferClaimed,
      WaitlistStatusKnown(value: WaitlistStatusValue.declined) =>
        l.offerDeclined,
      WaitlistStatusKnown(value: WaitlistStatusValue.expired) => l.offerExpired,
      WaitlistStatusKnown(value: WaitlistStatusValue.left) =>
        l.activityQueueLeft,
      WaitlistStatusKnown(value: WaitlistStatusValue.removed) =>
        l.activityQueueRemoved,
      _ => l.listingStatusUnknown,
    };
    final interactionId = entry.interactionId;
    return TaskCard(
      key: Key('waitlist-row-${entry.id}'),
      data: TaskCardData(
        title: title,
        status: StatusViewData(label: status),
      ),
      leading: const Icon(Icons.groups_outlined),
      onOpen: () => context.push(
        entry.status == WaitlistStatus.claimed && interactionId != null
            ? interactionTimelinePath(entry.listingId, interactionId)
            : '/listings/${Uri.encodeComponent(entry.listingId)}',
      ),
      actions: entry.status == WaitlistStatus.waiting
          ? WaitlistQueueControls(entry: entry, showPosition: false)
          : null,
    );
  }
}

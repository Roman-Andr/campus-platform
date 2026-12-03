import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../qr/presentation/qr_summary.dart';
import '../application/exchange.dart';
import '../application/listings.dart';
import 'cancellation.dart';
import 'components/listing_trust.dart';
import 'components/service_listing_layout.dart';
import 'interaction_widgets.dart';
import 'meeting_screen.dart';

/// A mutation of an exchange offer that keeps the card visible and explains
/// a failure locally.
class ExchangeAction extends ConsumerStatefulWidget {
  const ExchangeAction({
    required this.label,
    required this.run,
    this.buttonKey,
    this.filled = true,
    this.after,
    super.key,
  });

  final String label;
  final Future<void> Function() run;
  final Key? buttonKey;
  final bool filled;
  final VoidCallback? after;

  @override
  ConsumerState<ExchangeAction> createState() => _ExchangeActionState();
}

class _ExchangeActionState extends ConsumerState<ExchangeAction> {
  bool busy = false;
  String? error;

  Future<void> _run() async {
    if (busy) return;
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
      // The user kept the offer.
    } on Object catch (e) {
      if (!mounted) return;
      final message = exchangeFailureMessage(context.l10n, e);
      if (ApiFailure.from(e) case ProblemFailure(status: 409)) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(message)));
        refreshListings(ref);
      } else {
        setState(() => error = message);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = busy ? null : _run;
    final label = Text(widget.label);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (error != null) Text(error!, key: const Key('exchange-error')),
        if (widget.filled)
          FilledButton(
            key: widget.buttonKey,
            onPressed: onPressed,
            child: label,
          )
        else
          TextButton(key: widget.buttonKey, onPressed: onPressed, child: label),
      ],
    );
  }
}

/// The participant side of an exchange listing: the item they already bring
/// with the state and details of their latest proposal.
class ExchangeParticipation extends ConsumerWidget {
  const ExchangeParticipation({
    required this.listing,
    this.allowChanges = true,
    super.key,
  });

  final ListingOutput listing;
  final bool allowChanges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final own = ref.watch(exchangeOffersProvider(listing.id));
    return own.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Column(
        children: [
          Text(exchangeFailureMessage(l, e)),
          TextButton(
            onPressed: () => ref.invalidate(exchangeOffersProvider(listing.id)),
            child: Text(l.errorRetry),
          ),
        ],
      ),
      data: (items) {
        final offer =
            activeListingInteraction(items) ?? latestExchangeOffer(items);
        if (offer == null) return const SizedBox.shrink();
        final active =
            offer.status == InteractionStatus.pending ||
            offer.status == InteractionStatus.accepted;
        return _ExchangeOfferCard(
          offer: offer,
          timezone: listing.cityTimezone,
          city: listing.cityTimezone,
          mine: true,
          action: active && allowChanges && !own.isLoading
              ? ExchangeAction(
                  label: l.reservationCancel,
                  filled: false,
                  buttonKey: Key('exchange-offer-cancel-${offer.id}'),
                  run: () async {
                    final reason = await participantCancellationReason(
                      context,
                      ref,
                      listingId: offer.listingId,
                      interactionId: offer.id,
                    );
                    await ref
                        .read(campusApiProvider)
                        .listings
                        .transitionInteraction(
                          listingId: offer.listingId,
                          interactionId: offer.id,
                          body: TransitionInput(
                            status: InteractionStatus.cancelled,
                            reason: reason,
                          ),
                        );
                  },
                )
              : null,
        );
      },
    );
  }
}

/// One offer with its status, the reservation countdown and a timeline link.
class _ExchangeOfferCard extends StatelessWidget {
  const _ExchangeOfferCard({
    required this.offer,
    required this.timezone,
    required this.city,
    this.mine = false,
    this.action,
  });

  final InteractionOutput offer;
  final String timezone;
  final String city;
  final bool mine;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final description = offer.offerDescription;
    final text = mine
        ? (description == null
              ? l.exchangeOfferTitle
              : l.exchangeOfferMine(description))
        : (description == null
              ? l.exchangeOfferTitle
              : l.exchangeOfferItem(description));
    return ListingDetailCard(
      key: Key('exchange-offer-${offer.id}'),
      children: [
        if (!mine)
          Text(
            offer.participantName,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        Text(text, key: mine ? Key('exchange-offer-mine-${offer.id}') : null),
        if (offer.applicantTrust case final trust?)
          ApplicantTrustSummary(trust: trust),
        InteractionStatusText(item: offer, asLabel: true),
        MeetingSummary(item: offer, timezone: timezone, city: city),
        QrConfirmationSummary(item: offer, kind: 'exchange'),
        TimelineButton(item: offer),
        ?action,
      ],
    );
  }
}

/// The form a participant fills to offer their own item; the author later
/// chooses one offer.
class ExchangeOfferForm extends ConsumerStatefulWidget {
  const ExchangeOfferForm({required this.listing, this.onSent, super.key});

  final ListingOutput listing;
  final VoidCallback? onSent;

  @override
  ConsumerState<ExchangeOfferForm> createState() => _ExchangeOfferFormState();
}

class _ExchangeOfferFormState extends ConsumerState<ExchangeOfferForm> {
  final description = TextEditingController();
  bool busy = false;
  String? fieldError;
  String? error;

  @override
  void dispose() {
    description.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (busy) return;
    final l = context.l10n;
    final fieldError = exchangeOfferError(l, description.text);
    setState(() {
      this.fieldError = fieldError;
      error = null;
    });
    if (fieldError != null) return;
    setState(() => busy = true);
    try {
      await ref
          .read(campusApiProvider)
          .listings
          .offerExchange(
            listingId: widget.listing.id,
            body: ExchangeOfferInput(description: description.text.trim()),
          );
      if (!mounted) return;
      description.clear();
      refreshListings(ref);
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(l.exchangeOfferSent)));
      widget.onSent?.call();
    } on Object catch (e) {
      if (mounted) {
        setState(() => error = exchangeFailureMessage(l, e));
        if (ApiFailure.from(e) case ProblemFailure(status: 409)) {
          refreshListings(ref);
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listing = ref.watch(listingProvider(widget.listing.id));
    final offers = ref.watch(exchangeOffersProvider(widget.listing.id));
    final online = ref.watch(networkStatusProvider);
    final ready =
        online &&
        (listing.value?.expiresAt?.isAfter(clock.now()) ?? false) &&
        !listing.isLoading &&
        !listing.hasError &&
        listing.value?.status == ListingStatus.active &&
        !offers.isLoading &&
        !offers.hasError &&
        activeListingInteraction(offers.value ?? const []) == null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        SectionHeading(title: l.exchangeOfferFormTitle),
        TextField(
          key: const Key('exchange-offer-description'),
          controller: description,
          minLines: 2,
          maxLines: null,
          decoration: CampusFieldStyles.tinted(
            context,
            InputDecoration(
              labelText: l.exchangeOfferDescriptionLabel,
              error: fieldError == null
                  ? null
                  : Text(
                      fieldError!,
                      key: const Key('exchange-offer-field-error'),
                    ),
            ),
          ),
          onChanged: (_) {
            if (fieldError != null) setState(() => fieldError = null);
          },
        ),
        if (!online)
          InlineNotice(message: l.offlineBanner, tone: NoticeTone.warning),
        if (error != null)
          InlineNotice(
            key: const Key('exchange-offer-error'),
            message: error!,
            tone: NoticeTone.error,
          ),
        if (ready || busy)
          BusyAction(
            key: const Key('exchange-offer-send'),
            onPressed: ready ? _send : null,
            busy: busy,
            label: l.exchangeOfferSend,
          ),
      ],
    );
  }
}

/// The author's view of every offer: the chosen one is accepted, the others
/// are rejected by the server.
class ExchangeOffersList extends ConsumerWidget {
  const ExchangeOffersList({
    required this.listing,
    this.allowChanges = true,
    super.key,
  });

  final ListingOutput listing;
  final bool allowChanges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final offers = ref.watch(exchangeOffersProvider(listing.id));
    return offers.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Column(
        children: [
          Text(exchangeFailureMessage(l, e)),
          TextButton(
            onPressed: () => ref.invalidate(exchangeOffersProvider(listing.id)),
            child: Text(l.errorRetry),
          ),
        ],
      ),
      data: (items) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeading(title: l.exchangeOfferTitle),
          if (items.isEmpty) Text(l.exchangeOfferListEmpty),
          for (final offer in items)
            _ExchangeOfferCard(
              offer: offer,
              timezone: listing.cityTimezone,
              city: listing.cityTimezone,
              action:
                  allowChanges &&
                      !offers.isLoading &&
                      listing.status == ListingStatus.active &&
                      offer.status == InteractionStatus.pending
                  ? ExchangeAction(
                      label: l.exchangeOfferAccept,
                      buttonKey: Key('exchange-accept-${offer.id}'),
                      after: () => ScaffoldMessenger.maybeOf(context)
                          ?.showSnackBar(
                            SnackBar(content: Text(l.exchangeOfferAccepted)),
                          ),
                      run: () => ref
                          .read(campusApiProvider)
                          .listings
                          .transitionInteraction(
                            listingId: listing.id,
                            interactionId: offer.id,
                            body: const TransitionInput(
                              status: InteractionStatus.accepted,
                            ),
                          ),
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

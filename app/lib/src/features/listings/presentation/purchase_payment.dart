import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/destinations.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/domain/qr_availability.dart';
import '../../qr/presentation/qr_summary.dart';
import '../application/listings.dart';
import '../application/meeting.dart';
import '../application/purchase.dart';
import '../domain/purchase.dart';
import 'components/listing_editor.dart' show editorCityTime;

class PurchasePickup extends StatelessWidget {
  const PurchasePickup({
    required this.listing,
    required this.time,
    required this.place,
    super.key,
  });

  final ListingOutput listing;
  final DateTime time;
  final String place;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FormSection(
      title: l.purchasePickupTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(editorCityTime(l, time, listing.cityTimezone)),
          Text(place),
        ],
      ),
    );
  }
}

/// The actions of the viewer of one share. The payment endpoint supplies
/// the role-specific permissions and the claim version used for a decision.
class _PurchasePayment extends ConsumerStatefulWidget {
  const _PurchasePayment({
    required this.listing,
    this.shareId,
    this.listingFresh = true,
  });

  final ListingOutput listing;
  final String? shareId;
  bool get organiser => shareId != null;
  final bool listingFresh;

  @override
  ConsumerState<_PurchasePayment> createState() => _PurchasePaymentState();
}

class _PurchasePaymentState extends ConsumerState<_PurchasePayment>
    with WidgetsBindingObserver {
  final _keys = MutationKeys();
  bool _busy = false;
  Object? _error;

  (String, String?) get _ids => (widget.listing.id, widget.shareId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  void _reload() {
    if (mounted) setState(() => _error = null);
    final interaction = ref
        .read(purchasePaymentProvider(_ids))
        .value
        ?.interactionId;
    ref.invalidate(purchasePaymentProvider(_ids));
    if (interaction != null) {
      ref.invalidate(meetingInteractionProvider((_ids.$1, interaction)));
    }
  }

  Future<void> _submit(PaymentStateOutput state, {bool? approve}) async {
    if (!ref.read(networkStatusProvider)) return;
    if (_busy) return;
    final claim = state.claim;
    final decision = approve == null || claim is! PaymentClaimOutput
        ? null
        : PaymentDecisionInput(approve: approve, version: claim.version);
    final intent = jsonEncode([
      state.interactionId,
      claim is PaymentClaimOutput ? claim.id : null,
      decision,
    ]);
    final options = Options(headers: {idempotencyKeyHeader: _keys.of(intent)});
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ref.read(campusApiProvider).listings;
      if (decision == null) {
        await api.claimMyPayment(listingId: _ids.$1, options: options);
      } else {
        await api.decideSharePayment(
          listingId: _ids.$1,
          interactionId: state.interactionId,
          body: decision,
          options: options,
        );
      }
      _keys.done(intent);
      if (mounted) refreshListings(ref);
    } on Object catch (error) {
      if (!mounted) return;
      final stale = switch (ApiFailure.from(error)) {
        ProblemFailure(status: 409) => true,
        _ => false,
      };
      setState(() {
        _error = error;
      });
      if (stale) ref.invalidate(purchasePaymentProvider(_ids));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final payment = ref.watch(purchasePaymentProvider(_ids));
    final state = payment.value;
    final interactionState = state == null
        ? null
        : ref.watch(meetingInteractionProvider((_ids.$1, state.interactionId)));
    final interaction = interactionState?.value;
    final issued = interaction?.status == InteractionStatus.completed;
    final status = state?.status.toJson();
    final fresh =
        payment is AsyncData<PaymentStateOutput?> && widget.listingFresh;
    final live =
        widget.listing.status == ListingStatus.active ||
        widget.listing.status == ListingStatus.busy;
    final canAct = ref.watch(networkStatusProvider) && fresh && !_busy && live;
    final (label, tone) = issued
        ? (l.purchaseShareIssued, NoticeTone.success)
        : _paymentStatus(
            l,
            status,
            organiser: widget.organiser,
            canClaim: state?.canClaim ?? false,
          );
    final showPickup =
        fresh &&
        live &&
        interactionState is AsyncData &&
        interaction != null &&
        qrInteractionState(purchaseKind, interaction) ==
            QrInteractionState.available &&
        status == 'confirmed';
    final meeting = interaction == null ? null : meetingOf(interaction);
    final statusDetail = issued
        ? l.purchaseIssuedHistory
        : switch (status) {
            'claimed' when !widget.organiser => l.purchaseWaitForOrganiser,
            'confirmed' => l.purchasePickupAfterPayment,
            _ => null,
          };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget? primary;
    Widget? secondary;
    if (issued && !widget.organiser) {
      primary = FilledButton(
        onPressed: () => context.go(CampusDestination.tasks.location),
        child: Text(l.shellTasks),
      );
    } else if (state != null && !widget.organiser && state.canClaim) {
      primary = FilledButton(
        key: const Key('purchase-mark-paid'),
        onPressed: canAct ? () => _submit(state) : null,
        child: Text(l.purchaseMarkPaid),
      );
    } else if (state != null &&
        widget.organiser &&
        state.canRespond &&
        state.claim is PaymentClaimOutput) {
      primary = FilledButton(
        key: Key('purchase-confirm-${state.interactionId}'),
        onPressed: canAct ? () => _submit(state, approve: true) : null,
        child: Text(l.purchaseConfirmPaid),
      );
      secondary = OutlinedButton(
        key: Key('purchase-reject-${state.interactionId}'),
        onPressed: canAct ? () => _submit(state, approve: false) : null,
        child: Text(l.purchaseRejectPaid),
      );
    } else if (showPickup) {
      primary = FilledButton(
        key: const Key('purchase-open-qr'),
        onPressed: () => showCampusSheet<void>(
          context: context,
          builder: (sheetContext) => Padding(
            padding: CampusSpace.page,
            child: QrConfirmationSummary(
              item: interaction,
              kind: purchaseKind,
              closeSheet: true,
            ),
          ),
        ),
        child: Text(l.purchaseOpenPickup),
      );
    }
    return Scaffold(
      backgroundColor: Color.alphaBlend(
        colors.secondaryContainer.withValues(alpha: .28),
        colors.surfaceContainerLowest,
      ),
      appBar: AppBar(
        toolbarHeight: CampusGeometry.target,
        title: Text(l.appTitle, style: theme.textTheme.titleSmall),
        actions: [
          IconButton(
            tooltip: l.purchaseRefreshPayment,
            onPressed: _busy || payment.isLoading ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        bottom: primary == null,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: ListView(
              padding: CampusSpace.page,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    widget.organiser
                        ? l.purchasePaymentTitle
                        : l.purchaseOwnShareHeading,
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: CampusSpace.md),
                if (payment.isLoading || _busy) const LinearProgressIndicator(),
                if (payment.hasError || _error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                    child: InlineNotice(
                      tone: NoticeTone.warning,
                      message: switch (ApiFailure.from(
                        _error ?? payment.error!,
                      )) {
                        ProblemFailure(status: 409) => l.purchasePaymentChanged,
                        NetworkFailure() when state != null =>
                          l.purchaseStalePayment,
                        _ => apiFailureMessage(l, _error ?? payment.error!),
                      },
                      action: payment.hasError
                          ? TextButton(
                              onPressed: _reload,
                              child: Text(l.errorRetry),
                            )
                          : null,
                    ),
                  ),
                if (interactionState?.hasError ?? false)
                  InlineNotice(
                    message: apiFailureMessage(l, interactionState!.error!),
                    tone: NoticeTone.warning,
                  ),
                if (state == null && payment is AsyncData)
                  Text(l.listingUnavailable),
                if (state != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: CampusSpace.sm,
                    children: [
                      if (statusDetail == null)
                        Card(
                          margin: EdgeInsets.zero,
                          color: colors.surfaceContainerLowest,
                          child: Padding(
                            padding: CampusSpace.page,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.organiser
                                      ? interaction?.participantName ??
                                            l.purchaseShareTitle
                                      : widget.listing.title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  [
                                    l.purchasePaymentUnits(state.units),
                                    formatPurchaseMoney(l, state.amount),
                                  ].join(' · '),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (!widget.organiser && state.canClaim)
                        FormSection(
                          title: l.purchasePaymentToOrganiser,
                          child: Text(l.purchasePaymentDirect),
                        ),
                      if (tone == NoticeTone.information ||
                          (widget.organiser && status == 'claimed'))
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Chip(
                            key: const Key('purchase-payment-status'),
                            label: Text(label),
                            backgroundColor: colors.secondaryContainer,
                            side: BorderSide.none,
                            shape: const StadiumBorder(),
                          ),
                        )
                      else
                        InlineNotice(
                          key: const Key('purchase-payment-status'),
                          title: statusDetail == null ? null : label,
                          titleSpacing: CampusSpace.xs,
                          titleWeight: FontWeight.w700,
                          message: statusDetail ?? label,
                          tone: fresh ? tone : NoticeTone.information,
                          leadingIcon: fresh
                              ? switch (tone) {
                                  NoticeTone.success => Icons.check,
                                  NoticeTone.warning when status == 'claimed' =>
                                    Icons.schedule,
                                  _ => null,
                                }
                              : null,
                        ),
                      if (widget.organiser && state.canRespond) ...[
                        Text(
                          l.purchaseVerifyHeading,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(l.purchaseVerifyReceipt),
                        if (secondary != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: secondary,
                          ),
                      ],
                      if (!widget.organiser &&
                          status == 'claimed' &&
                          fresh &&
                          state.canDispute &&
                          !issued &&
                          live)
                        InlineNotice(
                          message: l.purchaseDisputeAvailable,
                          tone: NoticeTone.warning,
                        ),
                      if (!issued &&
                          meeting?.scheduledAt != null &&
                          meeting?.location != null)
                        PurchasePickup(
                          listing: widget.listing,
                          time: meeting!.scheduledAt!,
                          place: meeting.location!,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: primary == null
          ? null
          : Material(
              color: colors.surface,
              child: SafeArea(
                top: false,
                child: Align(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: CampusGeometry.readingWidth,
                    ),
                    child: Padding(
                      padding: CampusSpace.page,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: CampusSpace.xs,
                        children: [primary],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

(String, NoticeTone) _paymentStatus(
  AppLocalizations l,
  Object? status, {
  required bool organiser,
  bool canClaim = false,
}) => switch (status) {
  'claimed' => (
    organiser ? l.purchasePaymentMarked : l.purchasePaymentWaiting,
    NoticeTone.warning,
  ),
  'confirmed' => (l.purchasePaymentApproved, NoticeTone.success),
  'rejected' => (
    canClaim ? l.purchasePaymentDeclined : l.purchasePaymentDeclinedOwner,
    NoticeTone.error,
  ),
  'disputed' => (l.purchasePaymentDisputed, NoticeTone.warning),
  null => (l.purchasePaymentUnmarked, NoticeTone.information),
  _ => (l.listingStatusUnknown, NoticeTone.information),
};

class PurchasePaymentLink extends ConsumerWidget {
  const PurchasePaymentLink({
    required this.listingId,
    this.shareId,
    this.enabled = true,
    super.key,
  });

  final String listingId;
  final String? shareId;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final status = ref.watch(purchasePaymentProvider((listingId, shareId)));
    if (status is AsyncData && status.value == null) {
      return const SizedBox.shrink();
    }
    final query = shareId == null
        ? ''
        : '?share=${Uri.encodeQueryComponent(shareId!)}';
    final payment = status.value;
    final (label, tone) = _paymentStatus(
      l,
      payment?.status.toJson(),
      organiser: shareId != null,
      canClaim: payment?.canClaim ?? false,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (payment != null)
          StatusLabel(
            data: StatusViewData(label: label, tone: tone),
          ),
        TextButton.icon(
          key: Key(
            shareId == null
                ? 'purchase-payment-open'
                : 'purchase-payment-open-$shareId',
          ),
          onPressed: enabled
              ? () =>
                    context.push('/listings/$listingId/purchase-payment$query')
              : null,
          icon: const Icon(Icons.receipt_long_outlined),
          label: Text(
            shareId == null ? l.purchaseShareTitle : l.purchasePaymentTitle,
          ),
        ),
      ],
    );
  }
}

class PurchasePaymentScreen extends ConsumerWidget {
  const PurchasePaymentScreen({
    required this.listingId,
    this.shareId,
    super.key,
  });

  final String listingId;
  final String? shareId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final listing = ref.watch(listingProvider(listingId));
    final user = ref.watch(myProfileProvider);
    if (listing.value case final item?
        when user.value != null &&
            item.kind == purchaseKind &&
            (item.authorId == user.value!.id) == (shareId != null)) {
      return _PurchasePayment(
        listing: item,
        shareId: shareId,
        listingFresh: listing is AsyncData,
      );
    }
    final error = listing.error ?? user.error;
    return Scaffold(
      appBar: AppBar(title: Text(l.appTitle)),
      body: Center(
        child: error != null
            ? InlineNotice(
                message: apiFailureMessage(l, error),
                tone: NoticeTone.warning,
                action: TextButton(
                  onPressed: () => refreshListings(ref),
                  child: Text(l.errorRetry),
                ),
              )
            : listing.isLoading || user.isLoading
            ? const CircularProgressIndicator()
            : Text(l.listingUnavailable),
      ),
    );
  }
}

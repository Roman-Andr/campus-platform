import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../application/listings.dart';
import '../application/meeting.dart';
import '../application/purchase.dart';
import '../domain/purchase.dart';
import 'interaction_form_fields.dart';
import 'purchase_payment.dart' show PurchasePickup;

class PurchasePaymentSetup extends ConsumerStatefulWidget {
  const PurchasePaymentSetup({
    required this.listing,
    required this.composition,
    required this.fresh,
    super.key,
  });

  final ListingOutput listing;
  final PurchaseComposition composition;
  final bool fresh;

  @override
  ConsumerState<PurchasePaymentSetup> createState() =>
      _PurchasePaymentSetupState();
}

enum _Setup { price, start, reschedule }

class _PurchasePaymentSetupState extends ConsumerState<PurchasePaymentSetup>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final _form = GlobalKey<FormState>();
  final _price = TextEditingController();
  final _reason = TextEditingController();
  final _place = TextEditingController();
  final _keys = MutationKeys();
  _Setup? _editing;
  int? _version;
  DateTime? _time;
  DateTime? _serverNow;
  bool _busy = false;
  bool _stale = false;
  Object? _error;
  String? _pendingIntent;

  bool get _started => widget.composition.pickupAt != null;
  bool get _live =>
      widget.listing.status == ListingStatus.active ||
      widget.listing.status == ListingStatus.busy;

  @override
  void dispose() {
    _price.dispose();
    _reason.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _open(_Setup mode) async {
    if (_busy) return;
    setState(() {
      _editing = mode;
      _version = widget.listing.version;
      _price.text = widget.composition.unitPrice;
      _reason.clear();
      _place.text = widget.composition.pickupLocation ?? '';
      _time = widget.composition.pickupAt;
      _serverNow = null;
      _error = null;
      _stale = false;
      _pendingIntent = null;
    });
    if (mode != _Setup.price) await _readTime();
  }

  Future<void> _readTime() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final time = await ref.read(campusApiProvider).serverTime.serverTime();
      if (mounted) {
        setState(() {
          _serverNow = time.now;
          _time ??= time.now.add(const Duration(days: 1));
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = widget.listing.id;
      final current = await ref.refresh(listingProvider(id).future);
      if (!mounted) return;
      final composition = purchaseCompositionProvider(id);
      ref.invalidate(composition);
      await ref.read(composition.future);
      if (!mounted) return;
      setState(() {
        _version = current.version;
        _stale = false;
        _pendingIntent = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(_Setup mode) async {
    if (_busy ||
        ref.read(networkAvailabilityProvider).value == false ||
        !(_form.currentState?.validate() ?? false)) {
      return;
    }
    final price = mode == _Setup.price
        ? ActualPurchasePrice(
            pricePerUnit: ActualPurchasePricePricePerUnit.fromJson(
              normalizePurchasePrice(_price.text)!,
            ),
            reason: _reason.text.trim(),
          )
        : null;
    final pickup = mode == _Setup.price
        ? null
        : PurchasePickupInput(time: _time!, location: _place.text.trim());
    final intent = jsonEncode([mode.name, price, pickup]);
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final id = widget.listing.id;
      final api = ref.read(campusApiProvider).listings;
      if (_pendingIntent != intent) {
        final current = await api.getListing(listingId: id);
        if (!mounted) return;
        if (current.version != _version) {
          setState(() => _stale = true);
          return;
        }
      }
      _pendingIntent = intent;
      final options = Options(
        headers: {idempotencyKeyHeader: _keys.of(intent)},
      );
      switch (mode) {
        case _Setup.price:
          await api.changeActualPurchasePrice(
            listingId: id,
            body: price!,
            options: options,
          );
        case _Setup.start:
          await api.startPurchasePayment(
            listingId: id,
            body: pickup!,
            options: options,
          );
        case _Setup.reschedule:
          await api.reschedulePurchasePickup(
            listingId: id,
            body: pickup!,
            options: options,
          );
      }
      _keys.done(intent);
      if (!mounted) return;
      setState(() => _editing = null);
      refreshListings(ref);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _stale = switch (ApiFailure.from(error)) {
          ProblemFailure(status: 409) => true,
          _ => false,
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    final online = ref.watch(networkStatusProvider);
    final disconnected = ref.watch(networkAvailabilityProvider).value == false;
    final mode = _editing;
    final stale = _stale || !widget.fresh || widget.listing.version != _version;
    final allowed =
        _live && purchaseStageOf(widget.listing) == PurchaseStage.fixed;
    final stillApplicable =
        allowed && (mode == _Setup.reschedule ? _started : !_started);
    final time = widget.composition.pickupAt;
    final place = widget.composition.pickupLocation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        if (time != null && place != null)
          PurchasePickup(listing: widget.listing, time: time, place: place),
        if (mode == null && allowed)
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              if (!_started)
                OutlinedButton(
                  key: const Key('purchase-edit-price'),
                  onPressed: online && widget.fresh
                      ? () => _open(_Setup.price)
                      : null,
                  child: Text(l.purchaseChangePrice),
                ),
              FilledButton(
                key: const Key('purchase-setup-pickup'),
                onPressed: online && widget.fresh
                    ? () => _open(_started ? _Setup.reschedule : _Setup.start)
                    : null,
                child: Text(
                  _started
                      ? l.purchaseReschedulePickup
                      : l.purchaseStartPayment,
                ),
              ),
            ],
          ),
        if (mode != null) ...[
          if (stale || !stillApplicable)
            InlineNotice(
              message: l.listingEditorVersionChanged,
              tone: NoticeTone.warning,
              action: TextButton(
                onPressed: _busy ? null : _reload,
                child: Text(l.purchaseRefreshData),
              ),
            ),
          if (_error case final error?)
            InlineNotice(
              message: switch (ApiFailure.from(error)) {
                ProblemFailure(
                  code: ProblemCodeKnown(
                    value: ProblemCodeValue.listingPurchasePriceReasonInvalid,
                  ),
                ) =>
                  l.purchasePriceReasonInvalid,
                ProblemFailure(status: 409) => l.listingEditorVersionChanged,
                _ => meetingFailureMessage(l, error),
              },
              tone: NoticeTone.error,
            ),
          FormSection(
            title: switch (mode) {
              _Setup.price => l.purchaseActualPrice,
              _Setup.start => l.purchaseStartPayment,
              _Setup.reschedule => l.purchaseReschedulePickup,
            },
            description: mode == _Setup.reschedule
                ? l.purchaseRescheduleHint
                : null,
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: CampusSpace.sm,
                children: [
                  if (mode == _Setup.price) ...[
                    TextFormField(
                      key: const Key('purchase-actual-price'),
                      controller: _price,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: l.purchaseActualPrice,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) =>
                          normalizePurchasePrice(value ?? '') == null
                          ? l.purchasePriceInvalid
                          : null,
                    ),
                    TextFormField(
                      key: const Key('purchase-price-reason'),
                      controller: _reason,
                      enabled: !_busy,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: l.purchasePriceReason,
                      ),
                      validator: (value) => value?.trim().isNotEmpty == true
                          ? null
                          : l.listingEditorRequired,
                    ),
                  ] else ...[
                    if (_serverNow case final now?)
                      FormField<DateTime>(
                        initialValue: _time,
                        validator: (value) =>
                            meetingTimeError(l, value, now: now),
                        builder: (field) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AgreementTimeField(
                              value: _time ?? now.add(const Duration(days: 1)),
                              now: now,
                              timezone: widget.listing.cityTimezone,
                              city: widget.listing.cityTimezone,
                              enabled: !_busy,
                              onChanged: (time) {
                                field.didChange(time);
                                setState(() => _time = time);
                              },
                            ),
                            if (field.errorText case final message?)
                              Text(message),
                          ],
                        ),
                      )
                    else
                      TextButton(
                        onPressed: _busy ? null : _readTime,
                        child: Text(l.errorRetry),
                      ),
                    TextFormField(
                      key: const Key('purchase-pickup-location'),
                      controller: _place,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        labelText: l.purchasePickupPlace,
                      ),
                      validator: (value) => meetingPlaceError(l, value),
                    ),
                  ],
                  FilledButton(
                    key: const Key('purchase-save-setup'),
                    onPressed:
                        _busy ||
                            disconnected ||
                            stale ||
                            !stillApplicable ||
                            (mode != _Setup.price && _serverNow == null)
                        ? null
                        : () => _save(mode),
                    child: Text(l.profileSave),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _editing = null),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

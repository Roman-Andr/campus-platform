import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../../chat/application/chats.dart';
import '../../disputes/presentation/interaction_disputes.dart';
import '../../profile/application/my_profile.dart';
import '../application/help_config.dart';
import '../application/listing_editor_mutation.dart';
import '../application/listings.dart';
import '../application/meeting.dart' show meetingOf;
import '../application/purchase.dart';
import '../application/waitlist.dart';
import '../domain/purchase.dart';
import 'cancellation.dart';
import 'components/listing_editor.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_trust.dart';
import 'components/local_listing_draft.dart';
import 'components/service_listing_layout.dart';
import 'listings_screens.dart';
import 'purchase_payment.dart';
import 'purchase_setup.dart';
import 'waitlist_widgets.dart';

/// Explains the purchase conflicts of the server (Problem Details).
String purchaseFailureMessage(AppLocalizations l, Object error) =>
    switch (ApiFailure.from(error)) {
      ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.listingPurchaseClosed),
      ) =>
        l.purchaseCollectionClosed,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseUnitsUnavailable,
        ),
        :final problem,
      ) =>
        switch (problem.additionalProperties['available']) {
          final num available when available > 0 => l.purchaseUnitsUnavailable(
            available.toInt(),
          ),
          _ => l.purchaseShareNoUnits,
        },
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseLeaveRequiresApproval,
        ),
      ) =>
        l.purchaseLeaveApprovalRequired,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseShareExists,
        ),
      ) =>
        l.purchaseShareExists,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseVolumeInvalid,
        ),
      ) =>
        l.purchaseVolumeInvalid,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseDeadlineInvalid,
        ),
      ) =>
        l.purchaseDeadlineInvalid,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseWithdrawalExists,
        ),
      ) =>
        l.purchaseLeaveRequestPending,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseWithdrawalMissing,
        ),
      ) =>
        l.purchaseLeaveRequestMissing,
      ProblemFailure(
        code: ProblemCodeKnown(value: ProblemCodeValue.listingPurchaseNotFixed),
      ) =>
        l.purchaseNotFixed,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseCapacityConflict,
        ),
      ) =>
        l.purchaseCapacityConflict,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseSharePaymentPending,
        ),
      ) =>
        l.purchaseWithdrawalPaymentPending,
      ProblemFailure(
        code: ProblemCodeKnown(
          value: ProblemCodeValue.listingPurchaseRefundRequired,
        ),
      ) =>
        l.purchaseRefundWarning,
      ProblemFailure(status: 404) => l.listingUnavailable,
      _ => apiFailureMessage(l, error),
    };

/// Creates a group purchase with its unit price, volume bounds and deadline
/// (ТЗ п. 5.1.1, модуль 4, п. 13).
class CreatePurchaseScreen extends ConsumerStatefulWidget {
  const CreatePurchaseScreen({super.key});

  @override
  ConsumerState<CreatePurchaseScreen> createState() =>
      _CreatePurchaseScreenState();
}

class _CreatePurchaseScreenState extends ConsumerState<CreatePurchaseScreen>
    with LocalListingDraft<CreatePurchaseScreen> {
  late final _mutation = ListingEditorMutation(
    () => draftIdentity,
    checkpointDraft,
  );
  final _unit = TextEditingController();
  final _draftScope = ListingDraftScope();

  @override
  String get draftKind => 'purchase';

  @override
  Map<String, Object?> snapshotDraft() => {
    'title': _title.text,
    'description': _description.text,
    'unit': _unit.text,
    'price': _price.text,
    'min': _min.text,
    'max': _max.text,
    'deadline': _deadline.toUtc().toIso8601String(),
    'visibility': _scope.toJson(),
    'area': _draftScope.snapshot(ref.read(myProfileProvider).value, _scope),
    'audience': _audience.toJson(),
    'categoryId': _categoryId,
    'trustMinimum': _trust.minimum.text,
    'trustNoShows': _trust.noUncontestedNoShows,
  };

  @override
  void restoreDraft(Map<String, Object?> draft) {
    _title.text = draft.text('title');
    _description.text = draft.text('description');
    _unit.text = draft.text('unit');
    _price.text = draft.text('price');
    _min.text = draft.text('min');
    _max.text = draft.text('max');
    _deadline = draft.date('deadline') ?? _deadline;
    _scope = draft.visibility ?? _scope;
    _draftScope.restore(draft['area'] as String?);
    _audience = draft.audience ?? _audience;
    _categoryId = draft['categoryId'] as String?;
    _trust.minimum.text = draft.text('trustMinimum');
    _trust.noUncontestedNoShows = draft['trustNoShows'] == true;
  }

  final _title = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _min = TextEditingController(text: '1');
  final _max = TextEditingController();
  Visibility _scope = Visibility.city;
  Audience _audience = Audience.students;
  String? _categoryId;
  late DateTime _deadline = clock.now().add(const Duration(days: 3));

  final _trust = ListingTrustDraft();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _price.dispose();
    _unit.dispose();
    _min.dispose();
    _max.dispose();
    _trust.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = context.l10n;
    final price = normalizePurchasePrice(_price.text)!;
    final min = int.parse(_min.text.trim());
    final max = int.parse(_max.text.trim());
    final user = ref.read(myProfileProvider).value;
    if (!listingEditorScopes(user).contains(_scope) ||
        !_draftScope.matches(user, _scope)) {
      return;
    }
    final employee = user?.accountType == UserOutputAccountType.employee;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final body = PurchaseInput(
      trustMinCompleted: _trust.minimumForCreation,
      trustNoUncontestedNoShows: _trust.noShowsForCreation,
      title: _title.text.trim(),
      description: _description.text.trim(),
      visibility: _scope,
      audience: employee ? Audience.community : _audience,
      categoryId: _categoryId,
      pricePerUnit: PurchaseInputPricePerUnit.fromJson(price),
      unitLabel: _unit.text.trim(),
      expectedAreaId: _draftScope.snapshot(user, _scope),
      minUnits: min,
      maxUnits: max,
      collectionDeadline: _deadline,
    );
    final api = ref.read(campusApiProvider).listings;
    await _mutation.save(
      body,
      (options) => api.publishPurchase(body: body, options: options),
    );
    if (!mounted) return;
    await discardPublishedDraft();
    if (!mounted) return;
    refreshListings(ref);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(l.purchasePublished)));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final config = ref.watch(helpConfigProvider);
    final user = ref.watch(myProfileProvider).value;
    final scopes = listingEditorScopes(user);
    final scopeAvailable =
        scopes.contains(_scope) && _draftScope.matches(user, _scope);
    final employee = user?.accountType == UserOutputAccountType.employee;
    final categories = ref.watch(nonFoodListingCategoriesProvider);
    final timezone = user?.cityTimezone ?? draftTimezone ?? 'UTC';
    final today = tz.TZDateTime.from(clock.now(), cityLocation(timezone));
    final firstDate = DateTime(today.year, today.month, today.day);
    final lastDate = firstDate.add(config.listingLifetime);
    observeDraft();
    return ListingEditorFrame(
      key: draftFormKey,
      onDraftChanged: observeDraft,
      loadingDraft: !draftLoaded,
      saveDraft: saveLocalDraft,
      title: l.purchaseCreateTitle,
      submitLabel: l.listingPublish,
      submitKey: const Key('purchase-submit'),
      enabled: user != null && scopeAvailable,
      save: _save,
      failureMessage: purchaseFailureMessage,
      preview: () => [
        Text(_title.text.trim(), style: Theme.of(context).textTheme.titleLarge),
        Text(_description.text.trim()),
        EditorSnapshotValue(l.purchaseUnitLabel, _unit.text.trim()),
        EditorSnapshotValue(
          l.purchasePrice,
          formatPurchaseMoney(l, normalizePurchasePrice(_price.text)!),
        ),
        EditorSnapshotValue(l.purchaseMinUnits, _min.text.trim()),
        EditorSnapshotValue(l.purchaseMaxUnits, _max.text.trim()),
        EditorSnapshotValue(
          l.purchaseCollectionDeadline,
          editorCityTime(l, _deadline, timezone),
        ),
        EditorSnapshotValue(l.listingScope, scopeName(l, _scope)),
        EditorSnapshotValue(
          l.listingAudience,
          employee || _audience == Audience.community
              ? l.listingCommunity
              : l.listingStudents,
        ),
      ],
      sections: [
        FormSection(
          title: l.collectiveEditorDetails,
          child: EditorFieldGroup(
            children: [
              categories.when(
                loading: () => const LinearProgressIndicator(),
                error: (error, _) => Column(
                  children: [
                    Text(apiFailureMessage(l, error)),
                    TextButton(
                      onPressed: () =>
                          ref.invalidate(listingCategoriesProvider),
                      child: Text(l.errorRetry),
                    ),
                  ],
                ),
                data: (items) => items.isEmpty
                    ? Text(l.listingCategoriesEmpty)
                    : DropdownButtonFormField<String>(
                        key: const Key('purchase-category'),
                        isExpanded: true,
                        initialValue:
                            items.any((item) => item.id == _categoryId)
                            ? _categoryId
                            : null,
                        decoration: InputDecoration(
                          labelText: l.listingCategory,
                        ),
                        items: [
                          for (final item in items)
                            DropdownMenuItem(
                              value: item.id,
                              child: Text(item.name),
                            ),
                        ],
                        validator: (value) =>
                            items.any((item) => item.id == value)
                            ? null
                            : l.profileChoose,
                        onChanged: (value) =>
                            setState(() => _categoryId = value),
                      ),
              ),
              TextFormField(
                key: const Key('purchase-title'),
                controller: _title,
                decoration: InputDecoration(labelText: l.listingTitle),
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.listingEditorRequired
                    : null,
              ),
              TextFormField(
                key: const Key('purchase-description'),
                controller: _description,
                decoration: InputDecoration(labelText: l.listingDescription),
                minLines: 3,
                maxLines: null,
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.listingEditorRequired
                    : null,
              ),
            ],
          ),
        ),
        FormSection(
          title: l.purchaseEditorTerms,
          description: l.purchaseEditorDirectPayment,
          child: EditorFieldGroup(
            children: [
              TextFormField(
                key: const Key('purchase-unit'),
                controller: _unit,
                decoration: InputDecoration(
                  labelText: l.purchaseUnitLabel,
                  hintText: l.purchaseUnitHint,
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? l.listingEditorRequired
                    : null,
              ),
              TextFormField(
                key: const Key('purchase-price'),
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: l.purchasePrice,
                  errorMaxLines: 6,
                ),
                validator: (value) =>
                    normalizePurchasePrice(value ?? '') == null
                    ? l.purchasePriceInvalid
                    : null,
              ),
              TextFormField(
                key: const Key('purchase-min-units'),
                controller: _min,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l.purchaseMinUnits,
                  errorMaxLines: 6,
                ),
                validator: (value) {
                  final min = int.tryParse(value?.trim() ?? '');
                  return min == null || min < 1 ? l.purchaseMinInvalid : null;
                },
              ),
              TextFormField(
                key: const Key('purchase-max-units'),
                controller: _max,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l.purchaseMaxUnits,
                  errorMaxLines: 6,
                ),
                validator: (value) {
                  final max = int.tryParse(value?.trim() ?? '');
                  final min = int.tryParse(_min.text.trim());
                  if (max == null || max < 1) return l.purchaseMinInvalid;
                  if (min != null && max < min) {
                    return l.purchaseMaxBelowMin(min);
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        FormSection(
          title: l.purchaseCollectionDeadline,
          child: EditorDateTimeField(
            key: const Key('purchase-deadline-field'),
            value: _deadline,
            timezone: timezone,
            firstDate: firstDate,
            lastDate: lastDate,
            validator: () {
              final issue = purchaseDeadlineIssue(
                _deadline,
                lifetime: config.listingLifetime,
              );
              return issue == null
                  ? null
                  : purchaseDeadlineError(
                      l,
                      issue,
                      lifetimeDays: config.listingLifetimeDays,
                    );
            },
            onChanged: (value) => setState(() => _deadline = value),
          ),
        ),
        FormSection(
          key: ValueKey(('purchase-visibility', scopeAvailable)),
          title: l.listingEditorScopeAndAudience,
          child: EditorFieldGroup(
            children: [
              DropdownButtonFormField<Visibility>(
                key: const Key('purchase-scope'),
                isExpanded: true,
                initialValue: scopeAvailable ? _scope : null,
                decoration: InputDecoration(
                  labelText: l.listingScope,
                  errorText: scopeAvailable
                      ? null
                      : l.itemEditorUnavailableScope,
                ),
                items: [
                  for (final scope in scopes)
                    DropdownMenuItem(
                      value: scope,
                      child: Text(scopeName(l, scope)),
                    ),
                ],
                onChanged: user == null
                    ? null
                    : (value) => setState(() {
                        _scope = value!;
                        _draftScope.choose(user, _scope);
                      }),
              ),
              DropdownButtonFormField<Audience>(
                key: const Key('purchase-audience'),
                isExpanded: true,
                initialValue: employee ? Audience.community : _audience,
                decoration: InputDecoration(labelText: l.listingAudience),
                items: [
                  DropdownMenuItem(
                    value: Audience.students,
                    child: Text(l.listingStudents),
                  ),
                  DropdownMenuItem(
                    value: Audience.community,
                    child: Text(l.listingCommunity),
                  ),
                ],
                onChanged: user == null || employee
                    ? null
                    : (value) => setState(() => _audience = value!),
              ),
            ],
          ),
        ),
        ListingTrustFields(draft: _trust),
      ],
    );
  }
}

/// Price, volume and deadline of a purchase on its card.
class PurchaseSummary extends StatelessWidget {
  const PurchaseSummary({required this.listing, super.key});

  final ListingOutput listing;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final stage = purchaseStageOf(listing);
    final deadline = listing.purchaseCollectionDeadline;
    final price = listing.purchaseUnitPrice;
    final min = listing.purchaseMinUnits;
    final time = deadline == null
        ? null
        : formatCityTime(
            deadline,
            timezone: listing.cityTimezone,
            city: listing.cityTimezone,
            l10n: l,
            includeDate: true,
          );
    final limit = purchaseLimit(listing);
    return ListingDetailCard(
      key: const Key('purchase-summary'),
      children: [
        Column(
          spacing: CampusSpace.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusLabel(
                key: const Key('purchase-stage'),
                data: StatusViewData(
                  label: purchaseStageLabel(l, stage),
                  tone: stage == PurchaseStage.cancelled
                      ? NoticeTone.warning
                      : NoticeTone.information,
                ),
              ),
            ),
            if (price != null)
              ScopeBadge(
                key: const Key('purchase-unit-price'),
                icon: Icons.receipt_long_outlined,
                label: l.purchaseUnitPriceValue(formatPurchaseMoney(l, price)),
              ),
            if (listing.purchaseUnitLabel case final unit?)
              Text(l.purchaseUnitValue(unit)),
            Text(
              purchaseCollectedLabel(l, listing),
              key: const Key('purchase-collected'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (limit != null && limit > 0 && stage != PurchaseStage.cancelled)
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: (listing.purchaseTakenUnits / limit).clamp(0.0, 1.0),
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.controlRadius,
                  ),
                ),
              ),
            if (min != null)
              Text(
                l.purchaseMinimumValue(min),
                key: const Key('purchase-minimum'),
              ),
            if (stage == PurchaseStage.fixed &&
                listing.purchaseFixedUnits != null)
              Text(
                l.purchaseFixedUnitsValue(listing.purchaseFixedUnits!),
                key: const Key('purchase-fixed-units'),
              ),
            if (time != null)
              ScopeBadge(
                key: const Key('purchase-deadline'),
                icon: Icons.event_outlined,
                label: l.purchaseCollectionDeadlineValue(time),
              ),
            if (stage != PurchaseStage.cancelled)
              InlineNotice(message: l.purchasePaymentDirect, liveRegion: false),
          ],
        ),
      ],
    );
  }
}

/// The own share of a purchase: join, change units, leave, or ask to leave
/// once the composition is fixed.
class PurchaseShareSection extends ConsumerWidget {
  const PurchaseShareSection({
    required this.listing,
    this.fresh = true,
    super.key,
  });

  final ListingOutput listing;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final shareState = ref.watch(myPurchaseShareProvider(listing.id));
    final canAct = fresh && shareState is AsyncData;
    return ListingDetailCard(
      children: [
        shareState.when(
          loading: () => const SizedBox.shrink(),
          error: (error, _) => InlineNotice(
            message: purchaseFailureMessage(l, error),
            tone: NoticeTone.warning,
            action: TextButton(
              onPressed: () =>
                  ref.invalidate(myPurchaseShareProvider(listing.id)),
              child: Text(l.errorRetry),
            ),
          ),
          data: (share) => share == null
              ? _PurchaseParticipation(listing: listing, fresh: canAct)
              : _PurchaseOwnShare(
                  key: ValueKey('purchase-share-${share.id}-${share.units}'),
                  listing: listing,
                  share: share,
                  fresh: canAct,
                ),
        ),
      ],
    );
  }
}

class _PurchaseParticipation extends ConsumerWidget {
  const _PurchaseParticipation({required this.listing, required this.fresh});

  final ListingOutput listing;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = myWaitlistEntryProvider(listing.id);
    final state = ref.watch(provider);
    final entry = state.value;
    final live =
        listing.status == ListingStatus.active ||
        listing.status == ListingStatus.busy;
    final canAct =
        ref.watch(networkStatusProvider) && fresh && state is AsyncData && live;
    if (entry != null && waitlistIsActive(entry.status)) {
      return Column(
        spacing: CampusSpace.sm,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (entry.status == WaitlistStatus.offered)
            PlaceOfferCard(entry: entry, allowChanges: canAct)
          else ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusLabel(
                data: StatusViewData(
                  label: l.waitlistWaiting,
                  tone: NoticeTone.warning,
                ),
              ),
            ),
            if (entry.units case final units?)
              Text(l.purchaseQueueRequested(units)),
            WaitlistQueueControls(entry: entry, allowChanges: canAct),
          ],
        ],
      );
    }
    final collecting = purchaseCollectionOpen(listing, clock.now());
    final fixed = live && purchaseStageOf(listing) == PurchaseStage.fixed;
    return Column(
      spacing: CampusSpace.sm,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error case final error?)
          InlineNotice(
            message: waitlistFailureMessage(l, error),
            tone: NoticeTone.warning,
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: Text(l.errorRetry),
            ),
          ),
        if (listing.purchasePaymentStarted)
          PurchasePaymentLink(
            listingId: listing.id,
            enabled: fresh && ref.watch(networkStatusProvider),
          ),
        if (collecting || fixed)
          _PurchaseJoinForm(listing: listing, enabled: canAct, fixed: fixed)
        else if (!listing.purchasePaymentStarted)
          Text(
            l.purchaseCollectionClosed,
            key: const Key('purchase-collection-closed'),
          ),
      ],
    );
  }
}

class _PurchaseJoinForm extends ConsumerStatefulWidget {
  const _PurchaseJoinForm({
    required this.listing,
    required this.enabled,
    required this.fixed,
  });

  final bool enabled;
  final bool fixed;
  final ListingOutput listing;

  @override
  ConsumerState<_PurchaseJoinForm> createState() => _PurchaseJoinFormState();
}

class _PurchaseJoinFormState extends ConsumerState<_PurchaseJoinForm> {
  final _form = GlobalKey<FormState>();
  final _units = TextEditingController(text: '1');
  int? _unavailableAtVersion;

  @override
  void dispose() {
    _units.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listing = widget.listing;
    final available = _unavailableAtVersion == listing.version
        ? 0
        : purchaseAvailableUnits(listing);
    final joiningQueue = widget.fixed || available == 0;
    return Form(
      key: _form,
      child: Column(
        key: const Key('purchase-join'),
        spacing: CampusSpace.sm,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(title: l.purchaseShareTitle),
          if (joiningQueue)
            Text(widget.fixed ? l.purchaseQueueFixed : l.purchaseShareNoUnits)
          else
            Text(
              l.purchaseShareAvailable(available),
              key: const Key('purchase-share-available'),
            ),
          TextFormField(
            key: const Key('purchase-share-units'),
            controller: _units,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l.purchaseShareInput),
            onChanged: (_) => setState(() {}),
            validator: (_) {
              final units = int.tryParse(_units.text.trim());
              if (joiningQueue) {
                return units == null || units < 1
                    ? l.purchaseUnitsPositive
                    : null;
              }
              return purchaseUnitsError(l, listing, units);
            },
          ),
          if (!joiningQueue)
            Text(
              l.purchaseShareAmount(
                formatPurchaseMoney(
                  l,
                  purchaseAmount(
                    listing.purchaseUnitPrice ?? '0',
                    int.tryParse(_units.text.trim()) ?? 0,
                  ),
                ),
              ),
              key: const Key('purchase-amount-preview'),
            ),
          ListingAction(
            label: joiningQueue ? l.waitlistJoin : l.purchaseShareJoin,
            buttonKey: Key(
              joiningQueue ? 'purchase-queue-join' : 'purchase-share-join',
            ),
            failureMessage: joiningQueue
                ? waitlistFailureMessage
                : purchaseFailureMessage,
            enabled: widget.enabled,
            run: () async {
              if (!(_form.currentState?.validate() ?? false)) {
                throw const InvalidListingForm();
              }
              final units = int.parse(_units.text.trim());
              final api = ref.read(campusApiProvider).listings;
              if (joiningQueue) {
                await api.joinListingWaitlist(
                  listingId: listing.id,
                  body: WaitlistJoinInput(units: units),
                );
                return;
              }
              try {
                await api.joinListingPurchase(
                  listingId: listing.id,
                  body: ShareInput(units: units),
                );
              } on Object catch (error) {
                if (ApiFailure.from(error)
                    case ProblemFailure(
                      code: ProblemCodeKnown(
                        value: ProblemCodeValue.listingPurchaseUnitsUnavailable,
                      ),
                      :final problem,
                    )
                    when mounted &&
                        problem.additionalProperties['available'] == 0) {
                  setState(() => _unavailableAtVersion = listing.version);
                }
                rethrow;
              }
            },
            after: joiningQueue
                ? null
                : () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text(l.purchaseShareJoined)),
                  ),
          ),
          if (joiningQueue && !widget.fixed)
            TextButton(
              onPressed: !widget.enabled
                  ? null
                  : () {
                      setState(() => _unavailableAtVersion = null);
                      refreshListings(ref);
                    },
              child: Text(l.waitlistRefresh),
            ),
        ],
      ),
    );
  }
}

class _PurchaseOwnShare extends ConsumerWidget {
  const _PurchaseOwnShare({
    required this.listing,
    required this.share,
    required this.fresh,
    super.key,
  });

  final ListingOutput listing;
  final PurchaseShareOutput share;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final stage = purchaseStageOf(listing) ?? purchaseStageValue(share.stage);
    final units = share.units ?? 0;
    final open = purchaseCollectionOpen(listing, clock.now());
    final payment = listing.purchasePaymentStarted
        ? ref.watch(purchasePaymentProvider((listing.id, null)))
        : null;
    final paymentStatus = payment?.value?.status.toJson();
    final canWithdraw =
        fresh &&
        share.stage != 'paid' &&
        (payment == null ||
            (payment is AsyncData &&
                (paymentStatus == null || paymentStatus == 'rejected')));
    final meeting = meetingOf(InteractionOutput.fromJson(share.toJson()));
    return Column(
      spacing: CampusSpace.sm,
      key: const Key('purchase-own-share'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(title: l.purchaseShareTitle),
        Text(
          l.purchaseShareUnits(units),
          key: const Key('purchase-share-units-value'),
        ),
        Text(
          l.purchaseShareAmount(formatPurchaseMoney(l, share.amount)),
          key: const Key('purchase-share-amount'),
        ),
        if (stage == PurchaseStage.collecting) ...[
          if (open) ...[
            _PurchaseChangeForm(
              key: ValueKey('purchase-change-${share.id}-${share.units}'),
              listing: listing,
              share: share,
              enabled: fresh,
            ),
            ListingAction(
              label: l.purchaseShareLeave,
              buttonKey: const Key('purchase-share-leave'),
              enabled: fresh,
              failureMessage: purchaseFailureMessage,
              run: () async {
                await ref
                    .read(campusApiProvider)
                    .listings
                    .leaveMyPurchaseShare(listingId: listing.id);
                if (context.mounted) {
                  revokeListingGroup(ref, listing.id, ListChatsKind.purchase);
                }
              },
              after: () => ScaffoldMessenger.maybeOf(context)
                  ?.showSnackBar(SnackBar(content: Text(l.purchaseShareLeft))),
            ),
          ] else
            Text(
              l.purchaseCollectionClosed,
              key: const Key('purchase-collection-closed'),
            ),
        ],
        if (meeting?.scheduledAt case final time?)
          if (meeting?.location case final place?)
            PurchasePickup(listing: listing, time: time, place: place),
        if (listing.purchasePaymentStarted)
          PurchasePaymentLink(
            listingId: listing.id,
            enabled: fresh && ref.watch(networkStatusProvider),
          ),
        if (stage == PurchaseStage.fixed)
          InteractionDisputes(
            listing: listing,
            interactionId: share.id,
            isPurchaseParticipant: true,
          ),
        if (stage == PurchaseStage.fixed)
          _PurchaseWithdrawalWindow(
            listing: listing,
            share: share,
            canWithdraw: canWithdraw,
            approval: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.purchaseLeaveApprovalRequired,
                  key: const Key('purchase-leave-approval-required'),
                ),
                if (share.leaveRequestedAt == null)
                  ListingAction(
                    label: l.purchaseLeaveRequest,
                    buttonKey: const Key('purchase-request-leave'),
                    failureMessage: purchaseFailureMessage,
                    run: () async {
                      final reason = await participantCancellationReason(
                        context,
                        ref,
                        listingId: listing.id,
                        interactionId: share.id,
                      );
                      await ref
                          .read(campusApiProvider)
                          .listings
                          .requestMyPurchaseWithdrawal(
                            listingId: listing.id,
                            body: WithdrawalInput(reason: reason),
                          );
                    },
                    after: () => ScaffoldMessenger.maybeOf(context)
                        ?.showSnackBar(
                          SnackBar(content: Text(l.purchaseLeaveRequestSent)),
                        ),
                  )
                else ...[
                  Text(
                    l.purchaseLeaveRequestPending,
                    key: const Key('purchase-leave-request-pending'),
                  ),
                  ListingAction(
                    label: l.purchaseLeaveCancel,
                    buttonKey: const Key('purchase-cancel-leave'),
                    failureMessage: purchaseFailureMessage,
                    run: () async {
                      await ref
                          .read(campusApiProvider)
                          .listings
                          .cancelMyPurchaseWithdrawal(listingId: listing.id);
                    },
                    after: () => ScaffoldMessenger.maybeOf(context)
                        ?.showSnackBar(
                          SnackBar(
                            content: Text(l.purchaseLeaveRequestCancelled),
                          ),
                        ),
                  ),
                ],
              ],
            ),
          ),
        if (stage == PurchaseStage.cancelled)
          Text(
            l.purchaseStageCancelled,
            key: const Key('purchase-collection-cancelled'),
          ),
      ],
    );
  }
}

/// A countdown anchored to the server sample. The leave endpoint still
/// checks the exact boundary and the participant's current payment state.
class _PurchaseWithdrawalWindow extends ConsumerStatefulWidget {
  const _PurchaseWithdrawalWindow({
    required this.listing,
    required this.share,
    required this.canWithdraw,
    required this.approval,
  });

  final ListingOutput listing;
  final PurchaseShareOutput share;
  final bool canWithdraw;
  final Widget approval;

  @override
  ConsumerState<_PurchaseWithdrawalWindow> createState() =>
      _PurchaseWithdrawalWindowState();
}

class _PurchaseWithdrawalWindowState
    extends ConsumerState<_PurchaseWithdrawalWindow> {
  Timer? _timer;
  final _keys = MutationKeys();

  (String, String) get _ids => (widget.listing.id, widget.share.id);

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = ref.watch(purchasePriceChangeProvider(_ids));
    final change = result.value;
    final remaining = change?.remaining ?? Duration.zero;
    final open = remaining > Duration.zero;
    final minutes = (remaining.inMicroseconds / Duration.microsecondsPerMinute)
        .ceil();
    _timer?.cancel();
    if (open) {
      final tick = Duration(seconds: (remaining.inSeconds % 60) + 1);
      _timer = Timer(
        tick < remaining ? tick : remaining,
        () => setState(() {}),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        if (change != null)
          InlineNotice(
            tone: NoticeTone.warning,
            message: [
              l.purchasePriceChangedReason(change.reason),
              if (open && change.canLeave && widget.canWithdraw)
                l.purchaseWithdrawalRemaining(minutes ~/ 60, minutes % 60)
              else if (!open)
                l.purchaseWithdrawalClosed,
            ].join('\n'),
          ),
        if (result.isLoading) const LinearProgressIndicator(),
        if (result.hasError)
          InlineNotice(
            message: purchaseFailureMessage(l, result.error!),
            tone: NoticeTone.warning,
            action: TextButton(
              onPressed: () =>
                  ref.invalidate(purchasePriceChangeProvider(_ids)),
              child: Text(l.errorRetry),
            ),
          ),
        if (widget.canWithdraw && result is AsyncData)
          if (open && change?.canLeave == true)
            ListingAction(
              label: l.purchaseLeaveWithoutPenalty,
              buttonKey: const Key('purchase-leave-without-penalty'),
              failureMessage: purchaseFailureMessage,
              run: () async {
                final intent = widget.share.id;
                try {
                  await ref
                      .read(campusApiProvider)
                      .listings
                      .leaveMyPurchaseShare(
                        listingId: widget.listing.id,
                        options: Options(
                          headers: {idempotencyKeyHeader: _keys.of(intent)},
                        ),
                      );
                  _keys.done(intent);
                } on Object catch (error) {
                  if (mounted && ApiFailure.from(error) is ProblemFailure) {
                    refreshListings(ref);
                  }
                  rethrow;
                }
                if (mounted) {
                  revokeListingGroup(
                    ref,
                    widget.listing.id,
                    ListChatsKind.purchase,
                  );
                }
              },
            )
          else
            widget.approval,
      ],
    );
  }
}

class _PurchaseChangeForm extends ConsumerStatefulWidget {
  const _PurchaseChangeForm({
    required this.listing,
    required this.share,
    required this.enabled,
    super.key,
  });

  final ListingOutput listing;
  final PurchaseShareOutput share;
  final bool enabled;

  @override
  ConsumerState<_PurchaseChangeForm> createState() =>
      _PurchaseChangeFormState();
}

class _PurchaseChangeFormState extends ConsumerState<_PurchaseChangeForm> {
  final _form = GlobalKey<FormState>();
  late final _units = TextEditingController(text: '${widget.share.units ?? 1}');

  @override
  void dispose() {
    _units.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final own = widget.share.units ?? 0;
    final available = purchaseAvailableUnits(widget.listing, ownUnits: own);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l.purchaseShareAvailable(available),
            key: const Key('purchase-share-available'),
          ),
          TextFormField(
            key: const Key('purchase-share-units'),
            controller: _units,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l.purchaseShareInput),
            onChanged: (_) => setState(() {}),
            validator: (_) => purchaseUnitsError(
              l,
              widget.listing,
              int.tryParse(_units.text.trim()),
              ownUnits: own,
            ),
          ),
          Text(
            l.purchaseNewAmount(
              formatPurchaseMoney(
                l,
                purchaseAmount(
                  widget.listing.purchaseUnitPrice ?? '0',
                  int.tryParse(_units.text.trim()) ?? 0,
                ),
              ),
            ),
            key: const Key('purchase-amount-preview'),
          ),
          ListingAction(
            label: l.purchaseShareChange,
            buttonKey: const Key('purchase-share-change'),
            enabled: widget.enabled,
            failureMessage: purchaseFailureMessage,
            run: () async {
              if (!(_form.currentState?.validate() ?? false)) {
                throw const InvalidListingForm();
              }
              final units = int.parse(_units.text.trim());
              await ref
                  .read(campusApiProvider)
                  .listings
                  .changeMyPurchaseShare(
                    listingId: widget.listing.id,
                    body: ShareInput(units: units),
                  );
            },
            after: () => ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(SnackBar(content: Text(l.purchaseShareChanged))),
          ),
        ],
      ),
    );
  }
}

/// The whole composition with amounts, shown to the organiser.
///
/// A participant's request to leave a fixed purchase is decided here.
class PurchaseCompositionSection extends ConsumerWidget {
  const PurchaseCompositionSection({
    required this.listingId,
    this.listing,
    this.fresh = true,
    super.key,
  });

  final String listingId;
  final ListingOutput? listing;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final compositionState = ref.watch(purchaseCompositionProvider(listingId));
    return compositionState.when(
      skipError: true,
      loading: () => const LinearProgressIndicator(),
      error: (error, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(purchaseFailureMessage(l, error)),
          TextButton(
            onPressed: () =>
                ref.invalidate(purchaseCompositionProvider(listingId)),
            child: Text(l.errorRetry),
          ),
        ],
      ),
      data: (composition) => Column(
        key: const Key('purchase-composition'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.sm,
        children: [
          if (compositionState.hasError)
            InlineNotice(
              message: purchaseFailureMessage(l, compositionState.error!),
              tone: NoticeTone.warning,
              action: TextButton(
                onPressed: () =>
                    ref.invalidate(purchaseCompositionProvider(listingId)),
                child: Text(l.errorRetry),
              ),
            ),
          if (listing case final item?)
            PurchasePaymentSetup(
              listing: item,
              composition: composition,
              fresh:
                  ref.watch(networkStatusProvider) &&
                  fresh &&
                  compositionState is AsyncData,
            ),
          ListingDetailCard(
            children: [
              SectionHeading(title: l.purchaseCompositionTitle),
              Text(
                l.purchaseCompositionTotal(
                  composition.totalUnits,
                  formatPurchaseMoney(l, composition.totalAmount),
                ),
                key: const Key('purchase-composition-total'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (composition.items?.isEmpty ?? true)
                Text(l.purchaseCompositionEmpty),
            ],
          ),
          for (final item in composition.items ?? const <PurchaseShareOutput>[])
            _CompositionTile(
              key: ValueKey(item.id),
              listingId: listingId,
              listing: listing,
              item: item,
              fresh:
                  ref.watch(networkStatusProvider) &&
                  fresh &&
                  compositionState is AsyncData,
            ),
        ],
      ),
    );
  }
}

class _CompositionTile extends ConsumerWidget {
  const _CompositionTile({
    required this.listingId,
    required this.listing,
    required this.item,
    required this.fresh,
    super.key,
  });

  final String listingId;
  final PurchaseShareOutput item;
  final ListingOutput? listing;
  final bool fresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final pending = item.leaveRequestedAt != null;
    return ListingDetailCard(
      key: Key('purchase-composition-item-${item.id}'),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(item.participantName),
          subtitle: Text(
            [
              l.purchaseShareUnits(item.units ?? 0),
              l.purchaseShareAmount(formatPurchaseMoney(l, item.amount)),
            ].join(' · '),
          ),
        ),
        if (item.applicantTrust case final trust?)
          ApplicantTrustSummary(trust: trust),
        if (listing case final listing? when listing.purchasePaymentStarted)
          PurchasePaymentLink(
            listingId: listingId,
            shareId: item.id,
            enabled: fresh,
          ),
        if (pending && fresh) ...[
          Text(
            l.purchaseLeaveRequestedBy,
            key: Key('purchase-leave-request-${item.id}'),
          ),
          Wrap(
            spacing: 8,
            children: [
              ListingAction(
                label: l.purchaseLeaveApprove,
                buttonKey: Key('purchase-leave-approve-${item.id}'),
                failureMessage: purchaseFailureMessage,
                run: () => _decide(ref, approve: true),
                after: () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(l.purchaseLeaveApproved)),
                ),
              ),
              ListingAction(
                label: l.purchaseLeaveReject,
                buttonKey: Key('purchase-leave-reject-${item.id}'),
                failureMessage: purchaseFailureMessage,
                run: () => _decide(ref, approve: false),
                after: () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(content: Text(l.purchaseLeaveRejected)),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _decide(WidgetRef ref, {required bool approve}) => ref
      .read(campusApiProvider)
      .listings
      .decideMyPurchaseWithdrawal(
        listingId: listingId,
        interactionId: item.id,
        body: WithdrawalDecision(approve: approve),
      );
}

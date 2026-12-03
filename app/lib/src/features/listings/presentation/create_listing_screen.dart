import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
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
import '../../../core/router/destinations.dart';
import '../../profile/application/my_profile.dart';
import '../application/item_editor_submission.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';
import '../application/loan_config.dart';
import '../domain/event.dart';
import '../domain/loan.dart';
import 'components/item_editor_fields.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_trust.dart';
import 'listing_photos.dart';

class CreateListingScreen extends StatelessWidget {
  const CreateListingScreen({this.initial, this.kind = 'giveaway', super.key});
  final ListingOutput? initial;
  final String kind;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [listingPhotoDraftProvider.overrideWith(ListingPhotoDraft.new)],
    child: _ItemEditor(initial: initial, initialKind: kind),
  );
}

enum _Leave { keepEditing, save, discard }

class _ItemEditor extends ConsumerStatefulWidget {
  const _ItemEditor({required this.initial, required this.initialKind});
  final ListingOutput? initial;
  final String initialKind;

  @override
  ConsumerState<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends ConsumerState<_ItemEditor> {
  final _form = GlobalKey<FormState>();
  final _errorNotice = GlobalKey();
  final _submission = ItemEditorSubmission();
  late final _title = TextEditingController(text: widget.initial?.title ?? '');
  late final _description = TextEditingController(
    text: widget.initial?.description ?? '',
  );
  late final _exchangeTerms = TextEditingController(
    text: widget.initial?.exchangeTerms ?? '',
  );
  late final _initialDays =
      '${widget.initial?.loanDays ?? defaultLoanPeriodDays}';
  late final _loanDays = TextEditingController(text: _initialDays);
  late String _kind = widget.initial?.kind ?? widget.initialKind;
  late Visibility _scope = widget.initial?.visibility ?? Visibility.city;
  late Audience _audience = widget.initial?.audience ?? Audience.students;
  late String? _categoryId = widget.initial?.categoryId;
  List<int> _originalPhotoKeys = const [];
  List<String> _originalPhotoIds = const [];
  bool _receivedPhotos = false;
  bool _picking = false;
  bool? _savingDraft;
  bool _validatingDraft = false;
  bool _confirmingLeave = false;
  Object? _error;

  bool get _saving => _savingDraft != null;
  bool get _committed => _submission.listingCommitted;
  bool get _locked => _saving || _committed;

  bool _dirty(List<PhotoSlot> photos) =>
      _committed ||
      _picking ||
      _title.text != (widget.initial?.title ?? '') ||
      _description.text != (widget.initial?.description ?? '') ||
      (_kind == 'exchange' &&
          _exchangeTerms.text != (widget.initial?.exchangeTerms ?? '')) ||
      _loanDays.text != _initialDays ||
      _trust.minimumCompleted != (widget.initial?.trustMinCompleted ?? 0) ||
      _trust.noUncontestedNoShows !=
          (widget.initial?.trustNoUncontestedNoShows ?? false) ||
      _kind != (widget.initial?.kind ?? widget.initialKind) ||
      _scope != (widget.initial?.visibility ?? Visibility.city) ||
      _audience != (widget.initial?.audience ?? Audience.students) ||
      _categoryId != widget.initial?.categoryId ||
      !listEquals(photos.map((slot) => slot.key).toList(), _originalPhotoKeys);

  void _receivePhotos(
    AsyncValue<List<PhotoOutput>>? _,
    AsyncValue<List<PhotoOutput>> next,
  ) {
    final photos = next.value;
    if (photos == null || _receivedPhotos) return;
    _receivedPhotos = true;
    if (ref.read(listingPhotoDraftProvider).isNotEmpty) return;
    ref.read(listingPhotoDraftProvider.notifier).attached(photos);
    final slots = ref.read(listingPhotoDraftProvider);
    _originalPhotoKeys = slots.map((slot) => slot.key).toList();
    _originalPhotoIds = slots.map((slot) => slot.fileId!).toList();
  }

  late final _trust = ListingTrustDraft(widget.initial);

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _exchangeTerms.dispose();
    _loanDays.dispose();
    _trust.dispose();
    super.dispose();
  }

  bool _validate({required bool draft}) {
    _validatingDraft = draft;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isEmpty) return true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final field = invalid.first.context;
      if (field.mounted) {
        Scrollable.ensureVisible(
          field,
          duration: CampusMotion.duration(context, CampusMotion.content),
        );
      }
    });
    return false;
  }

  Future<void> _save({required bool draft}) async {
    if (_saving ||
        _picking ||
        ref.read(listingPhotoDraftProvider.notifier).busy) {
      return;
    }
    if (!_committed && !_validate(draft: draft)) return;
    final profile = ref.read(myProfileProvider).value;
    final categories = ref.read(listingCategoriesProvider).value;
    if (_accessReason(context.l10n, profile) != null ||
        (!_committed &&
            !draft &&
            (!listingEditorScopes(profile).contains(_scope) ||
                categories?.isNotEmpty != true))) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final photoIds = ref.read(listingPhotoDraftProvider.notifier).readyIds;
    setState(() {
      _savingDraft = draft;
      _error = null;
    });
    try {
      await _submission.save(
        api: ref.read(campusApiProvider),
        kind: _kind,
        fields: GiveawayInput(
          trustMinCompleted: _trust.minimumForCreation,
          trustNoUncontestedNoShows: _trust.noShowsForCreation,
          title: _title.text.trim(),
          description: _description.text.trim(),
          visibility: _scope,
          audience: _effectiveAudience(profile),
          categoryId: _categoryId,
          draft: draft,
        ),
        exchangeTerms: _kind == 'exchange' ? _exchangeTerms.text.trim() : null,
        loanDays: int.tryParse(_loanDays.text.trim()) ?? defaultLoanPeriodDays,
        initial: widget.initial,
        photoIds: photoIds,
        photosChanged: !listEquals(_originalPhotoIds, photoIds),
      );
      if (!mounted) return;
      refreshListings(ref);
      _close();
    } catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      if (_committed ||
          (failure is ProblemFailure &&
              failure.code == ProblemCode.listingVersionConflict)) {
        refreshListings(ref);
      }
      setState(() => _error = error);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_errorNotice.currentContext case final notice?) {
          unawaited(
            Scrollable.ensureVisible(
              notice,
              duration: CampusMotion.duration(notice, CampusMotion.content),
            ),
          );
        }
      });
    } finally {
      if (mounted) setState(() => _savingDraft = null);
    }
  }

  String? _accessReason(AppLocalizations l, UserOutput? profile) {
    if (profile == null) return l.shellCreateLoading;
    if (widget.initial == null && !canCreateEvent(profile)) {
      return l.listingForbidden;
    }
    return null;
  }

  Audience _effectiveAudience(UserOutput? profile) =>
      widget.initial == null &&
          profile?.accountType == UserOutputAccountType.employee
      ? Audience.community
      : _audience;

  void _close() {
    // Routed entries also need to update the router's location. Drafts open
    // as ordinary Navigator routes from the owner's actions.
    final router = GoRouter.maybeOf(context);
    if (ModalRoute.of(context)?.settings is Page && router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go(CampusDestination.homeLocation);
      }
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _leave() async {
    if (_saving || _confirmingLeave) return;
    if (!_dirty(ref.read(listingPhotoDraftProvider))) {
      _close();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _confirmingLeave = true;
    try {
      final l = context.l10n;
      final canSave =
          !_picking &&
          !ref.read(listingPhotoDraftProvider.notifier).busy &&
          _accessReason(l, ref.read(myProfileProvider).value) == null;
      final result = await showCampusDialog<_Leave>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.itemEditorUnsavedTitle),
          content: Text(
            _committed ? l.itemEditorPhotosUnsaved : l.itemEditorUnsavedBody,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(_Leave.keepEditing),
              child: Text(l.itemEditorKeepEditing),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(_Leave.discard),
              child: Text(l.itemEditorDiscard),
            ),
            FilledButton(
              onPressed: canSave
                  ? () => Navigator.of(dialog).pop(_Leave.save)
                  : null,
              child: Text(_draftLabel(l)),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (result == _Leave.discard) _close();
      if (result == _Leave.save) await _save(draft: true);
    } finally {
      _confirmingLeave = false;
    }
  }

  String _draftLabel(AppLocalizations l) => _committed
      ? l.itemEditorSavePhotos
      : widget.initial == null
      ? l.listingSaveDraft
      : l.listingSaveChanges;

  Future<void> _preview({
    required Audience audience,
    required String? category,
    required List<PhotoSlot> photos,
  }) async {
    if (!_validate(draft: false)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final l = context.l10n;
    final cover = photos
        .where((slot) => slot.phase == PhotoSlotPhase.ready)
        .firstOrNull;
    final publish = await showCampusSheet<bool>(
      context: context,
      builder: (sheet) => Padding(
        padding: CampusSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeading(title: l.itemEditorPreview),
            InlineNotice(message: l.itemEditorPreviewNotice),
            const SizedBox(height: CampusSpace.md),
            FormSection(
              title: _title.text.trim(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cover != null)
                    PhotoTile(
                      stage: PhotoStage.ready,
                      label: l.photoPreview,
                      preview: listingPhotoPreview(cover),
                    ),
                  Text(_description.text.trim()),
                  if (_kind == 'exchange' &&
                      _exchangeTerms.text.trim().isNotEmpty) ...[
                    const SizedBox(height: CampusSpace.md),
                    SectionHeading(title: l.itemExchangeTerms),
                    Text(_exchangeTerms.text.trim()),
                  ],
                  const SizedBox(height: CampusSpace.md),
                  ScopeBadge(label: itemKindLabel(l, _kind)),
                  if (category != null) Text(category),
                  Text(itemScopeLabel(l, _scope)),
                  Text(itemAudienceLabel(l, audience)),
                  if (_kind == loanKind)
                    Text(l.loanPeriodValue(int.parse(_loanDays.text.trim()))),
                ],
              ),
            ),
            BottomActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(sheet).pop(),
                  child: Text(l.itemEditorKeepEditing),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(sheet).pop(true),
                  child: Text(l.listingPublish),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (mounted && publish == true) await _save(draft: false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final initial = widget.initial;
    final profile = ref.watch(myProfileProvider).value;
    final categories = ref.watch(listingCategoriesProvider);
    final photos = ref.watch(listingPhotoDraftProvider);
    final online = ref.watch(networkStatusProvider);
    final loanConfig = ref.watch(loanConfigProvider);
    final attached = initial == null
        ? null
        : ref.watch(listingPhotosProvider(initial.id));
    if (initial != null && !_receivedPhotos) {
      final provider = listingPhotosProvider(initial.id);
      ref.listen(provider, _receivePhotos);
      if (attached?.hasValue == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _receivePhotos(null, ref.read(provider));
        });
      }
    }
    final photosBusy = _picking || photos.any((slot) => slot.busy);
    final accessReason = _accessReason(l, profile);
    final canSave = !_saving && !photosBusy && accessReason == null;
    final scopes = listingEditorScopes(profile);
    final canPublish =
        canSave &&
        scopes.contains(_scope) &&
        categories.value?.isNotEmpty == true;
    final employee = profile?.accountType == UserOutputAccountType.employee;
    final audience = _effectiveAudience(profile);
    final error = _error;

    return PopScope(
      canPop: !_saving && !_dirty(photos),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Form(
        key: _form,
        onChanged: () => setState(() {}),
        child: EditorScaffold(
          title: switch (initial?.status) {
            null => l.itemEditorNew,
            ListingStatusKnown(value: ListingStatusValue.draft) =>
              l.listingEditDraft,
            _ => l.itemEditorEdit,
          },
          leading: BackButton(onPressed: _leave),
          sections: [
            if (error != null)
              KeyedSubtree(
                key: _errorNotice,
                child: InlineNotice(
                  key: const Key('listing-error'),
                  message: apiFailureMessage(l, error),
                  tone: NoticeTone.error,
                ),
              ),
            if (_committed) InlineNotice(message: l.itemEditorPhotosUnsaved),
            if (!online)
              InlineNotice(
                message: l.itemEditorOffline,
                tone: NoticeTone.warning,
              ),
            if (accessReason != null) InlineNotice(message: accessReason),
            ItemFormatSection(
              kind: _kind,
              onChanged: initial != null || _locked
                  ? null
                  : (kind) => setState(() => _kind = kind),
            ),
            FormSection(
              title: l.itemEditorDetails,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const Key('listing-title'),
                    controller: _title,
                    enabled: !_locked,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: l.listingTitle),
                    validator: _requiredText,
                  ),
                  const SizedBox(height: CampusSpace.md),
                  TextFormField(
                    key: const Key('listing-description'),
                    controller: _description,
                    enabled: !_locked,
                    decoration: InputDecoration(
                      labelText: l.listingDescription,
                    ),
                    minLines: 3,
                    maxLines: null,
                    validator: _requiredText,
                  ),
                  if (_kind == 'exchange') ...[
                    const SizedBox(height: CampusSpace.md),
                    TextFormField(
                      key: const Key('listing-exchange-terms'),
                      controller: _exchangeTerms,
                      enabled: !_locked,
                      decoration: InputDecoration(
                        labelText: l.itemExchangeTerms,
                        helperText: l.itemExchangeTermsOptional,
                      ),
                      minLines: 2,
                      maxLines: 5,
                    ),
                  ],
                  const SizedBox(height: CampusSpace.md),
                  _categoryField(categories),
                ],
              ),
            ),
            if (_kind == loanKind)
              LoanPeriodSection(
                controller: _loanDays,
                initial: initial,
                enabled: !_locked,
                maxDays: loanConfig.maxPeriodDays,
              ),
            FormSection(
              title: l.listingScope,
              child: ListingScopeFields(
                scopes: scopes,
                scope: _scope,
                audience: audience,
                onScopeChanged: initial != null || _locked
                    ? null
                    : (value) => setState(() => _scope = value!),
                onAudienceChanged:
                    initial != null || _locked || employee || profile == null
                    ? null
                    : (value) => setState(() => _audience = value!),
                notice: !scopes.contains(_scope)
                    ? l.itemEditorUnavailableScope
                    : initial != null
                    ? l.itemEditorVisibilityFixed
                    : employee
                    ? l.itemEditorEmployeeAudience
                    : null,
              ),
            ),
            FormSection(
              title: l.itemEditorPhotos,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (attached?.isLoading == true && !_receivedPhotos)
                    Semantics(
                      liveRegion: true,
                      child: Text(l.itemEditorLoadingPhotos),
                    ),
                  if (attached case AsyncError(:final error)
                      when !_receivedPhotos)
                    InlineNotice(
                      message: apiFailureMessage(l, error),
                      tone: NoticeTone.error,
                      action: TextButton(
                        onPressed: () =>
                            ref.invalidate(listingPhotosProvider(initial!.id)),
                        child: Text(l.errorRetry),
                      ),
                    ),
                  ListingPhotosField(
                    enabled: !_saving && (initial == null || _receivedPhotos),
                    onPickingChanged: (picking) =>
                        setState(() => _picking = picking),
                  ),
                ],
              ),
            ),
            ListingTrustFields(
              draft: _trust,
              enabled: !_locked,
              onChanged: () => setState(() {}),
            ),
          ],
          actions: [
            if (photosBusy) InlineNotice(message: l.photoWait),
            if (initial == null && !_committed) ...[
              TextButton(
                onPressed: !canPublish
                    ? null
                    : () => _preview(
                        audience: audience,
                        category: categories.value
                            ?.where((item) => item.id == _categoryId)
                            .firstOrNull
                            ?.name,
                        photos: photos,
                      ),
                child: Text(l.itemEditorPreview),
              ),
              if (_savingDraft == true)
                BusyAction(
                  label: l.listingSaveDraft,
                  busy: true,
                  onPressed: null,
                )
              else
                OutlinedButton(
                  onPressed: canSave ? () => _save(draft: true) : null,
                  child: Text(l.listingSaveDraft),
                ),
              BusyAction(
                label: l.listingPublish,
                busy: _savingDraft == false,
                onPressed: canPublish ? () => _save(draft: false) : null,
              ),
            ] else
              BusyAction(
                label: _draftLabel(l),
                busy: _saving,
                onPressed: canSave ? () => _save(draft: true) : null,
              ),
          ],
        ),
      ),
    );
  }

  String? _requiredText(String? value) => value == null || value.trim().isEmpty
      ? context.l10n.signInNameRequired
      : null;

  Widget _categoryField(AsyncValue<List<CategoryOutput>> categories) {
    final l = context.l10n;
    final items = categories.value;
    if (items == null && categories.isLoading) {
      return Text(l.itemEditorLoadingCategories);
    }
    if (items == null || items.isEmpty) {
      return InlineNotice(
        message: categories.hasError
            ? apiFailureMessage(l, categories.error!)
            : l.listingCategoriesEmpty,
        tone: NoticeTone.warning,
        action: TextButton(
          onPressed: () => ref.invalidate(listingCategoriesProvider),
          child: Text(l.errorRetry),
        ),
      );
    }
    return DropdownButtonFormField<String>(
      key: const Key('listing-category'),
      isExpanded: true,
      initialValue: items.any((item) => item.id == _categoryId)
          ? _categoryId
          : null,
      decoration: InputDecoration(labelText: l.listingCategory),
      items: [
        for (final item in items)
          DropdownMenuItem(value: item.id, child: Text(item.name)),
      ],
      validator: (value) =>
          (_validatingDraft && value == null) ||
              items.any((item) => item.id == value)
          ? null
          : l.profileChoose,
      onChanged: _locked
          ? null
          : (value) => setState(() => _categoryId = value),
    );
  }
}

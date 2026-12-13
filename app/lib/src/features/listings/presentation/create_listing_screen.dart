import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show DioException;
import 'package:dio_smart_retry/dio_smart_retry.dart' show RequestOptionsX;
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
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
import '../application/assistant_listing_seed.dart';
import '../application/item_editor_submission.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';
import '../application/loan_config.dart';
import '../data/item_draft_store.dart';
import '../domain/event.dart';
import '../domain/food.dart';
import '../domain/loan.dart';
import 'components/draft_autosave.dart';
import 'components/food_publication_fields.dart';
import 'components/item_editor_fields.dart';
import 'components/listing_editor_binding.dart';
import 'components/listing_trust.dart';
import 'listing_photos.dart';

class CreateListingScreen extends ConsumerStatefulWidget {
  const CreateListingScreen({
    this.initial,
    this.kind = 'giveaway',
    this.assistantDraftId,
    this.assistantPreview,
    super.key,
  });
  final ListingOutput? initial;
  final String kind;
  final String? assistantDraftId;
  final AssistantListingPreview? assistantPreview;

  @override
  ConsumerState<CreateListingScreen> createState() =>
      _CreateListingScreenState();
}

class _CreateListingScreenState extends ConsumerState<CreateListingScreen> {
  // Each route reads its own snapshot, including when a previous editor
  // with the same entry is still mounted during its exit transition.
  final _route = Object();

  @override
  Widget build(BuildContext context) {
    final entry =
        AssistantListingSeed.entryFor(widget.kind, widget.assistantDraftId) ??
        [widget.kind, ?widget.initial?.id].join('/');
    final draftProvider = itemDraftSessionProvider((entry, _route));
    final session = ref.watch(draftProvider);
    return session.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => Scaffold(
        appBar: AppBar(leading: const BackButton()),
        body: InlineNotice(
          message: context.l10n.itemDraftReadFailed,
          tone: NoticeTone.error,
          action: TextButton(
            onPressed: () => ref.invalidate(draftProvider),
            child: Text(context.l10n.errorRetry),
          ),
        ),
      ),
      data: (local) => ProviderScope(
        key: ValueKey(local?.$1),
        overrides: [
          listingPhotoDraftProvider.overrideWith(ListingPhotoDraft.new),
        ],
        child: _ItemEditor(
          initial: widget.initial,
          initialKind: widget.kind,
          entry: entry,
          assistantPreview: widget.assistantPreview,
          owner: local?.$1,
          local: local?.$2,
        ),
      ),
    );
  }
}

enum _Leave { keepEditing, save, discard }

class _ItemEditor extends ConsumerStatefulWidget {
  const _ItemEditor({
    required this.initial,
    required this.initialKind,
    required this.entry,
    required this.assistantPreview,
    required this.owner,
    required this.local,
  });
  final String? owner;
  final ItemDraft? local;
  final ListingOutput? initial;
  final String initialKind;
  final String entry;
  final AssistantListingPreview? assistantPreview;

  @override
  ConsumerState<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends ConsumerState<_ItemEditor> {
  final _form = GlobalKey<FormState>();
  final _errorNotice = GlobalKey();
  late final _assistantForm = AssistantListingSeed.form(
    widget.assistantPreview,
  );
  Map<String, Object?> get _restored => widget.local?.form ?? _assistantForm;
  late final _submission = ItemEditorSubmission(
    listingId: _restored['listingId'] as String?,
  );
  late ItemCreateAttempt? _attempt = switch (_restored['attempt']) {
    final Map<String, Object?> json => ItemCreateAttempt.fromJson(json),
    _ => null,
  };
  late Map<String, Object?>? _savedForm = widget.local?.form;
  List<int> _savedPhotoKeys = const [];
  bool _localError = false;
  bool _recoveringPhotos = false;
  late final _title = TextEditingController(
    text: _restored['title'] as String? ?? widget.initial?.title ?? '',
  );
  late final _description = TextEditingController(
    text:
        _restored['description'] as String? ??
        widget.initial?.description ??
        '',
  );
  late final _exchangeTerms = TextEditingController(
    text:
        _restored['exchangeTerms'] as String? ??
        widget.initial?.exchangeTerms ??
        '',
  );
  late final _initialDays =
      '${widget.initial?.loanDays ?? defaultLoanPeriodDays}';
  late final _loanDays = TextEditingController(
    text: _restored['loanDays'] as String? ?? _initialDays,
  );
  late String _kind =
      _restored['kind'] as String? ??
      widget.initial?.kind ??
      widget.initialKind;
  late Visibility _scope = switch (_restored['scope']) {
    final String value => Visibility.fromJson(value),
    _ => widget.initial?.visibility ?? Visibility.city,
  };
  late Audience _audience = switch (_restored['audience']) {
    final String value => Audience.fromJson(value),
    _ => widget.initial?.audience ?? Audience.students,
  };
  late DateTime? _foodExpiresAt = switch (_restored['foodExpiresAt']) {
    final String value => DateTime.parse(value),
    _ => null,
  };
  late final _foodLifetime = TextEditingController(
    text: _restored['foodLifetime'] as String?,
  );
  late String? _categoryId =
      _restored['categoryId'] as String? ?? widget.initial?.categoryId;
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
  bool get _locked => _saving || _committed || _attempt != null;

  final _autosave = DraftAutosave<(String, List<ItemDraftPhoto>)>(
    (a, b) => a.$1 == b.$1 && listEquals(a.$2, b.$2),
  );

  void _observeDraft() {
    final owner = widget.owner;
    if (owner == null || _locked || _picking || _confirmingLeave) return;
    final store = ref.read(itemDraftStoreProvider);
    final form = _formSnapshot();
    final photos = [
      for (final photo in ref.read(listingPhotoDraftProvider))
        if (photo.bytes case final bytes?) (name: photo.name, bytes: bytes),
    ];
    _autosave.observe(
      (jsonEncode(form), photos),
      () => store.save(owner, widget.entry, ItemDraft(form, photos)),
      () {
        if (mounted) setState(() => _localError = true);
      },
    );
  }

  Map<String, Object?> _formSnapshot() => {
    'version': _restored['version'] ?? widget.initial?.version,
    'title': _title.text,
    'description': _description.text,
    'exchangeTerms': _exchangeTerms.text,
    'loanDays': _loanDays.text,
    'kind': _kind,
    'scope': _scope.toJson(),
    'audience': _audience.toJson(),
    'categoryId': _categoryId,
    'foodLifetime': _foodLifetime.text,
    if (_foodExpiresAt != null)
      'foodExpiresAt': _foodExpiresAt!.toIso8601String(),
    'trustMinimum': _trust.minimum.text,
    'trustNoShows': _trust.noUncontestedNoShows,
    'listingId': _submission.listingId,
    'attempt': _attempt?.toJson(),
  };

  Future<void> _checkpoint({bool includePhotos = true}) async {
    final photos = ref.read(listingPhotoDraftProvider);
    final form = _formSnapshot();
    final draft = ItemDraft(form, [
      for (final photo in photos)
        if (photo.bytes case final bytes?) (name: photo.name, bytes: bytes),
    ]);
    final store = ref.read(itemDraftStoreProvider);
    if (includePhotos) {
      await store.save(widget.owner!, widget.entry, draft);
    } else {
      await store.updateForm(widget.owner!, widget.entry, draft);
    }
    _savedForm = form;
    _savedPhotoKeys = photos.map((slot) => slot.key).toList();
  }

  Future<void> _saveLocally() async {
    if (_saving || _picking || widget.owner == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _savingDraft = true;
      _localError = false;
      _error = null;
    });
    try {
      await _checkpoint();
      if (mounted) _close();
    } catch (_) {
      if (mounted) setState(() => _localError = true);
    } finally {
      if (mounted) setState(() => _savingDraft = null);
    }
  }

  Future<void> _discardLocalDraft() async {
    if (_saving || _picking || _confirmingLeave) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _confirmingLeave = true;
    try {
      final l = context.l10n;
      final confirmed = await showCampusDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.itemDraftDiscard),
          content: Text(l.itemDraftDiscardBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(l.itemEditorKeepEditing),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(l.itemDraftDiscard),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() => _savingDraft = true);
      try {
        await ref
            .read(itemDraftStoreProvider)
            .remove(widget.owner!, widget.entry);
        if (mounted) _close();
      } catch (_) {
        if (mounted) setState(() => _localError = true);
      } finally {
        if (mounted) setState(() => _savingDraft = null);
      }
    } finally {
      _confirmingLeave = false;
    }
  }

  bool _dirty(List<PhotoSlot> photos) {
    if (_savedForm case final saved?) {
      final current = _formSnapshot();
      // Request identity belongs to the checkpoint, not to form edits.
      return _picking ||
          !mapEquals(
            {...saved}
              ..removeWhere((key, _) => key == 'attempt' || key == 'version'),
            current
              ..removeWhere((key, _) => key == 'attempt' || key == 'version'),
          ) ||
          !listEquals(photos.map((slot) => slot.key).toList(), _savedPhotoKeys);
    }
    return _committed ||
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
        _foodLifetime.text.isNotEmpty ||
        !listEquals(
          photos.map((slot) => slot.key).toList(),
          _originalPhotoKeys,
        );
  }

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
  void initState() {
    super.initState();
    if (widget.local case final local?) {
      _trust.minimum.text = local.form['trustMinimum'] as String;
      _trust.noUncontestedNoShows = local.form['trustNoShows'] as bool;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(listingPhotoDraftProvider.notifier).restoreLocal(local.photos);
        _savedPhotoKeys = ref
            .read(listingPhotoDraftProvider)
            .map((photo) => photo.key)
            .toList();
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _exchangeTerms.dispose();
    _loanDays.dispose();
    _foodLifetime.dispose();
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
    final photoDraft = ref.read(listingPhotoDraftProvider.notifier);
    if (_saving ||
        _picking ||
        photoDraft.busy ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    if (_attempt?.expired == true && !_committed) return;
    if (!_locked && !_validate(draft: draft)) return;
    final profile = ref.read(myProfileProvider).value;
    final categories = ref.read(listingCategoriesProvider).value;
    if (_accessReason(context.l10n, profile) != null ||
        (!_locked &&
            !draft &&
            (!listingEditorScopes(profile).contains(_scope) ||
                categories?.isNotEmpty != true))) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _savingDraft = draft;
      _error = null;
      _localError = false;
    });
    var firstCreate = false;
    final durable = widget.owner != null;
    try {
      if (durable) await _checkpoint();
      if (!mounted) return;
      final hadLocalPhotos = ref
          .read(listingPhotoDraftProvider)
          .any((photo) => photo.phase == PhotoSlotPhase.local);
      if (hadLocalPhotos) {
        _recoveringPhotos = true;
        await photoDraft.uploadLocal();
        if (!mounted) return;
      }
      // Restored photos stay in the form if an upload fails. The user can
      // retry or remove the photo before submitting the listing.
      if (_recoveringPhotos &&
          ref
              .read(listingPhotoDraftProvider)
              .any(
                (photo) =>
                    photo.phase == PhotoSlotPhase.failed ||
                    photo.phase == PhotoSlotPhase.rejected,
              )) {
        return;
      }
      final maxFoodMinutes = _foodLifetimeLimit(categories);
      final fields =
          _attempt?.fields ??
          GiveawayInput(
            trustMinCompleted: _trust.minimumForCreation,
            trustNoUncontestedNoShows: _trust.noShowsForCreation,
            title: _title.text.trim(),
            description: _description.text.trim(),
            visibility: _scope,
            audience: _effectiveAudience(profile),
            categoryId: _categoryId,
            foodExpiresAt: !draft && maxFoodMinutes != null
                ? foodDeadline(
                    _foodLifetime.text,
                    maxFoodMinutes,
                    original: _foodExpiresAt,
                  )
                : null,
            draft: draft,
          );
      if (durable &&
          widget.initial == null &&
          !_committed &&
          _attempt == null) {
        _attempt = ItemCreateAttempt.start(fields);
        try {
          await _checkpoint(includePhotos: false);
        } catch (_) {
          _attempt = null;
          rethrow;
        }
        if (!mounted) return;
        firstCreate = true;
      }
      final photoIds = photoDraft.readyIds;
      await _submission.save(
        api: ref.read(campusApiProvider),
        kind: _kind,
        fields: fields,
        exchangeTerms: _kind == 'exchange' ? _exchangeTerms.text.trim() : null,
        loanDays: int.tryParse(_loanDays.text.trim()) ?? defaultLoanPeriodDays,
        initial: widget.initial,
        photoIds: photoIds,
        photosChanged:
            widget.local?.form['listingId'] != null ||
            !listEquals(_originalPhotoIds, photoIds),
        createKey: _attempt?.key,
        initialVersion: _restored['version'] as int?,
        checkpointListing: durable
            ? () async {
                if (!mounted) throw StateError('Editor closed during save');
                await _checkpoint(includePhotos: false);
              }
            : null,
      );
      if (!mounted) return;
      if (durable) {
        await ref
            .read(itemDraftStoreProvider)
            .remove(widget.owner!, widget.entry);
      }
      if (!mounted) return;
      refreshListings(ref);
      _close();
    } catch (error) {
      if (!mounted) return;
      final failure = ApiFailure.from(error);
      if (failure case ProblemFailure(:final status, :final code)
          when firstCreate &&
              !_committed &&
              error is DioException &&
              error.requestOptions.attempt == 0 &&
              status >= 400 &&
              status < 500 &&
              status != 408 &&
              code != ProblemCode.idempotencyKeyReused) {
        _attempt = null;
        try {
          await _checkpoint(includePhotos: false);
        } catch (_) {
          _localError = true;
        }
        if (!mounted) return;
      }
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
      final local = widget.owner != null && !ref.read(networkStatusProvider);
      final canSave =
          !_picking &&
          (local ||
              (ref.read(networkStatusProvider) &&
                  !ref.read(listingPhotoDraftProvider.notifier).busy &&
                  _accessReason(l, ref.read(myProfileProvider).value) == null &&
                  (_committed || _attempt?.expired != true)));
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
              child: Text(local ? l.itemDraftSaveLocal : _draftLabel(l)),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (result == _Leave.discard) _close();
      if (result == _Leave.save) {
        if (local) {
          await _saveLocally();
        } else {
          await _save(draft: true);
        }
      }
    } finally {
      _confirmingLeave = false;
    }
  }

  String _draftLabel(AppLocalizations l) => _committed
      ? l.itemEditorSavePhotos
      : _attempt != null
      ? l.itemDraftRetryServer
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
    final profileState = ref.watch(myProfileProvider);
    final profile = profileState.value;
    final categories = ref.watch(listingCategoriesProvider);
    final photos = ref.watch(listingPhotoDraftProvider);
    final online = ref.watch(networkStatusProvider);
    final loanConfig = ref.watch(loanConfigProvider);
    ref.listen(networkAvailabilityProvider, (previous, next) {
      if (previous?.value == false && next.value == true) {
        if (ref.read(myProfileProvider).value == null) {
          ref.invalidate(myProfileProvider);
        }
        if (ref.read(listingCategoriesProvider).value == null) {
          ref.invalidate(listingCategoriesProvider);
        }
      }
    });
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
    final canSave =
        online &&
        !_saving &&
        !photosBusy &&
        accessReason == null &&
        (_committed || _attempt?.expired != true);
    final localOnly = !online && widget.owner != null;
    final canSaveLocal = !_saving && !_picking;
    final saveLabel = localOnly ? l.itemDraftSaveLocal : _draftLabel(l);
    final VoidCallback? saveDraft = localOnly
        ? (canSaveLocal ? _saveLocally : null)
        : (canSave ? () => _save(draft: true) : null);
    final scopes = listingEditorScopes(profile);
    final canPublish =
        canSave &&
        scopes.contains(_scope) &&
        categories.value?.isNotEmpty == true;
    final employee = profile?.accountType == UserOutputAccountType.employee;
    final audience = _effectiveAudience(profile);
    final error = _error;

    _observeDraft();
    return PopScope(
      canPop: !_saving && !_dirty(photos),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Form(
        key: _form,
        onChanged: () {
          _observeDraft();
          setState(() {});
        },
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
            if (_localError)
              InlineNotice(
                message: l.itemDraftWriteFailed,
                tone: NoticeTone.error,
              ),
            if (_savedForm != null)
              InlineNotice(
                message: l.itemDraftOnDevice,
                action: !_committed && (_attempt == null || _attempt!.expired)
                    ? TextButton(
                        onPressed: _saving || _picking
                            ? null
                            : _discardLocalDraft,
                        child: Text(l.itemDraftDiscard),
                      )
                    : null,
              ),
            if (_committed)
              InlineNotice(message: l.itemEditorPhotosUnsaved)
            else if (_attempt?.expired == true)
              InlineNotice(
                message: l.itemDraftRetryExpired,
                tone: NoticeTone.warning,
              )
            else if (_attempt != null)
              InlineNotice(message: l.itemDraftRetryPending),
            if (!online)
              InlineNotice(
                message: widget.owner == null
                    ? l.itemEditorOffline
                    : l.itemDraftOffline,
                tone: NoticeTone.warning,
                action: TextButton(
                  onPressed: () {
                    ref.invalidate(myProfileProvider);
                    ref.invalidate(listingCategoriesProvider);
                  },
                  child: Text(l.errorRetry),
                ),
              ),
            if (accessReason != null && (online || widget.owner == null))
              InlineNotice(
                message: accessReason,
                action: profileState.hasError
                    ? TextButton(
                        onPressed: () => ref.invalidate(myProfileProvider),
                        child: Text(l.errorRetry),
                      )
                    : null,
              ),
            ItemFormatSection(
              kind: _kind,
              onChanged: initial != null || _locked
                  ? null
                  : (kind) => setState(() {
                      if (kind != _kind &&
                          _foodLifetimeLimit(categories.value) != null) {
                        _categoryId = null;
                        _resetFoodLifetime();
                      }
                      _kind = kind;
                    }),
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
                  KeyedSubtree(
                    key: ValueKey(_kind),
                    child: _categoryField(categories),
                  ),
                  if (_foodLifetimeLimit(categories.value)
                      case final maxMinutes? when initial == null) ...[
                    const SizedBox(height: CampusSpace.md),
                    FoodPublicationFields(
                      lifetime: _foodLifetime,
                      original: _foodExpiresAt,
                      maxMinutes: maxMinutes,
                      publishing: () => !_validatingDraft,
                      enabled: !_locked,
                    ),
                  ],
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
                    deferUpload: widget.owner != null && !online,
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
            if (initial == null && !_committed && _attempt == null) ...[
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
                BusyAction(label: saveLabel, busy: true, onPressed: null)
              else
                OutlinedButton(onPressed: saveDraft, child: Text(saveLabel)),
              BusyAction(
                label: l.listingPublish,
                busy: _savingDraft == false,
                onPressed: canPublish ? () => _save(draft: false) : null,
              ),
            ] else
              BusyAction(label: saveLabel, busy: _saving, onPressed: saveDraft),
          ],
        ),
      ),
    );
  }

  String? _requiredText(String? value) => value == null || value.trim().isEmpty
      ? context.l10n.signInNameRequired
      : null;

  void _resetFoodLifetime() {
    _foodExpiresAt = null;
    _foodLifetime.clear();
  }

  int? _foodLifetimeLimit(List<CategoryOutput>? categories) =>
      _kind == 'giveaway'
      ? categories
            ?.where((category) => category.id == _categoryId)
            .firstOrNull
            ?.foodLifetimeMinutes
      : null;

  Widget _categoryField(AsyncValue<List<CategoryOutput>> categories) {
    final l = context.l10n;
    final initial = widget.initial;
    final published = initial != null && initial.status != ListingStatus.draft;
    final items = categories.value?.where((item) {
      if (published && initial.isFood) return item.id == initial.categoryId;
      return item.foodLifetimeMinutes == null ||
          (_kind == 'giveaway' && !published);
    }).toList();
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
          : (value) => setState(() {
              if (value != _categoryId) _resetFoodLifetime();
              _categoryId = value;
            }),
    );
  }
}

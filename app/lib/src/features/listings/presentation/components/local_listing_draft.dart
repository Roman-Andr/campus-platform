import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:uuid/uuid.dart';

import '../../../../core/api/api_client.dart'
    show AreaKind, Audience, UserOutput, Visibility;
import '../../../../core/auth/auth_session.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../affiliations/domain/affiliation.dart';
import '../../../profile/application/my_profile.dart';
import '../../data/item_draft_store.dart';
import 'draft_autosave.dart';

mixin LocalListingDraft<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  String get draftKind;
  String? get draftListingId => null;
  Map<String, Object?> snapshotDraft();
  void restoreDraft(Map<String, Object?> draft);
  List<ItemDraftPhoto> snapshotDraftPhotos() => const [];
  void restoreDraftPhotos(ItemDraft draft) {}

  String get _entry => [draftKind, ?draftListingId].join('/');

  String? _draftOwner;
  String draftIdentity = const Uuid().v7();
  String? draftTimezone;
  final _autosave = DraftAutosave<(String, List<ItemDraftPhoto>)>(
    (a, b) => a.$1 == b.$1 && listEquals(a.$2, b.$2),
  );
  bool _loadingDraft = true;
  bool get draftLoaded => !_loadingDraft;
  bool _draftRestored = false;
  Key get draftFormKey => ValueKey(_draftRestored);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final status = await ref.read(authStatusProvider.future);
        if (!mounted || status != AuthenticationStatus.authenticated) return;
        final store = ref.read(itemDraftStoreProvider);
        final owner = await ref.read(authStorageProvider).cacheNamespace();
        final draft = await store.load(owner, _entry);
        if (!mounted) return;
        _draftOwner = owner;
        if (draft != null) {
          final form = draft.form;
          draftIdentity = form['identity'] as String? ?? draftIdentity;
          draftTimezone = form['timezone'] as String?;
          restoreDraft(form);
          restoreDraftPhotos(draft);
          _draftRestored = true;
        }
      } on Exception {
        // Online publishing is still usable if device storage is unavailable.
      } finally {
        if (mounted) setState(() => _loadingDraft = false);
      }
    });
  }

  ItemDraft _localSnapshot() => ItemDraft({
    ...snapshotDraft(),
    'identity': draftIdentity,
    'timezone':
        ref.read(myProfileProvider).value?.cityTimezone ?? draftTimezone,
  }, snapshotDraftPhotos());

  void observeDraft() {
    final owner = _draftOwner;
    if (owner == null || _loadingDraft) return;
    final draft = _localSnapshot();
    final form = {...draft.form}..remove('timezone');
    final store = ref.read(itemDraftStoreProvider);
    _autosave.observe(
      (jsonEncode(form), draft.photos),
      () => store.save(owner, _entry, draft),
      () {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(context.l10n.listingLocalDraftSaveFailed)),
          );
        }
      },
    );
  }

  Future<void> saveLocalDraft() async {
    final owner = _draftOwner;
    if (owner == null) {
      throw StateError('Listing draft storage is unavailable.');
    }
    final draft = _localSnapshot();
    await ref.read(itemDraftStoreProvider).save(owner, _entry, draft);
    if (mounted) _refreshDraftEntry();
  }

  Future<void> checkpointDraft() async {
    if (_draftOwner != null) await saveLocalDraft();
  }

  Future<void> discardPublishedDraft() async {
    try {
      if (_draftOwner case final owner?) {
        await ref.read(itemDraftStoreProvider).remove(owner, _entry);
        if (mounted) _refreshDraftEntry();
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.listingLocalDraftDeleteFailed)),
        );
      }
    }
  }

  void _refreshDraftEntry() =>
      ref.invalidate(itemDraftSessionProvider((_entry, 'create-actions')));
}

/// Keeps an area's identity across a restart. An explicit selection can move
/// the draft to a different permitted area.
class ListingDraftScope {
  String? _area;

  void restore(String? area) => _area = area;
  void choose(UserOutput? user, Visibility visibility) {
    _area = _currentArea(user, visibility);
  }

  String? snapshot(UserOutput? user, Visibility visibility) =>
      _area ?? _currentArea(user, visibility);

  bool matches(UserOutput? user, Visibility visibility) =>
      _area == null || _area == _currentArea(user, visibility);

  String? _currentArea(UserOutput? user, Visibility visibility) {
    if (user?.cityId == null) return null;
    return switch (visibility) {
      Visibility.city || Visibility.university => user!.cityId,
      Visibility.faculty => user!.confirmedAreaId(AreaKind.faculty),
      Visibility.dormitory => user!.confirmedAreaId(AreaKind.dormitory),
      _ => null,
    };
  }
}

extension ListingDraftFields on Map<String, Object?> {
  String text(String key) => this[key] as String? ?? '';
  DateTime? date(String key) => DateTime.tryParse(text(key));
  Visibility? get visibility => this['visibility'] == null
      ? null
      : Visibility.fromJson(this['visibility']);
  Audience? get audience =>
      this['audience'] == null ? null : Audience.fromJson(this['audience']);
}

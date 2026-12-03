import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;
import 'package:uuid/uuid.dart';

import '../../../../core/api/api_client.dart'
    show AreaKind, Audience, UserOutput, Visibility;
import '../../../../core/l10n/l10n.dart';
import '../../../affiliations/domain/affiliation.dart';
import '../../../profile/application/my_profile.dart';
import '../../data/listing_drafts.dart';

mixin LocalListingDraft<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  ListingDraftKind get draftKind;
  String? get draftListingId => null;
  Map<String, Object?> snapshotDraft();
  void restoreDraft(Map<String, Object?> draft);

  ListingDrafts? _drafts;
  String draftIdentity = const Uuid().v7();
  String? draftTimezone;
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
        final store = await ref.read(listingDraftsProvider.future);
        if (!mounted) return;
        final draft = await store.load(draftKind, draftListingId);
        if (!mounted) return;
        _drafts = store;
        if (draft != null) {
          draftIdentity = draft['identity'] as String? ?? draftIdentity;
          draftTimezone = draft['timezone'] as String?;
          restoreDraft(draft);
          _draftRestored = true;
        }
      } on Exception {
        // Online publishing is still usable if device storage is unavailable.
      } finally {
        if (mounted) setState(() => _loadingDraft = false);
      }
    });
  }

  Future<void> saveLocalDraft() async {
    final drafts = _drafts;
    if (drafts == null) {
      throw StateError('Listing draft storage is unavailable.');
    }
    await drafts.save(draftKind, draftListingId, {
      ...snapshotDraft(),
      'identity': draftIdentity,
      'timezone':
          ref.read(myProfileProvider).value?.cityTimezone ?? draftTimezone,
    });
    if (mounted) ref.invalidate(newListingDraftsProvider);
  }

  Future<void> discardPublishedDraft() async {
    try {
      await _drafts?.delete(draftKind, draftListingId);
      if (mounted) ref.invalidate(newListingDraftsProvider);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.listingLocalDraftDeleteFailed)),
        );
      }
    }
  }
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

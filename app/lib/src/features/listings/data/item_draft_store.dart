import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/database/app_database.dart';

typedef ItemDraftPhoto = ({String name, Uint8List bytes});

class ItemDraft {
  const ItemDraft(this.form, this.photos);
  final Map<String, Object?> form;
  final List<ItemDraftPhoto> photos;
}

abstract interface class ItemDraftStore {
  Future<ItemDraft?> load(String owner, String entry);
  Future<void> save(String owner, String entry, ItemDraft draft);
  Future<void> updateForm(String owner, String entry, ItemDraft draft);
  Future<void> remove(String owner, String entry);
}

final itemDraftStoreProvider = Provider<ItemDraftStore>(
  (ref) => DriftItemDraftStore(ref.watch(appDatabaseProvider)),
);

final itemDraftSessionProvider =
    FutureProvider.family<(String, ItemDraft?)?, String>(
      (ref, entry) async {
        final signedIn = ref.watch(authStatusProvider).value;
        if (signedIn != AuthenticationStatus.authenticated) return null;
        final store = ref.watch(itemDraftStoreProvider);
        final owner = await ref.watch(authStorageProvider).cacheNamespace();
        return (owner, await store.load(owner, entry));
      },
      retry: (_, _) => null,
      isAutoDispose: true,
    );

/// Uses the same session namespace and sign-out cleanup as private feeds.
/// Keep each photo in its own row so encoding never needs a single large
/// string for all the photos. The form and photo order commit together.
class DriftItemDraftStore implements ItemDraftStore {
  const DriftItemDraftStore(this._db);
  final AppDatabase _db;

  String _key(String entry) => 'item-draft:$entry';

  Future<String?> _read(String owner, String key) async {
    final row =
        await (_db.select(_db.listingFeeds)
              ..where((row) => row.owner.equals(owner) & row.area.equals(key)))
            .getSingleOrNull();
    return row?.payload;
  }

  Future<void> _write(String owner, String key, String value) => _db
      .into(_db.listingFeeds)
      .insertOnConflictUpdate(
        ListingFeed(owner: owner, area: key, payload: value),
      );

  @override
  Future<ItemDraft?> load(String owner, String entry) =>
      _db.transaction(() async {
        final key = _key(entry);
        final payload = await _read(owner, key);
        if (payload == null) return null;
        final json = jsonDecode(payload) as Map<String, Object?>;
        final names = (json['photoNames'] as List<Object?>).cast<String>();
        return ItemDraft(json['form'] as Map<String, Object?>, [
          for (final (index, name) in names.indexed)
            (
              name: name,
              bytes: base64Decode((await _read(owner, '$key:$index'))!),
            ),
        ]);
      });

  @override
  Future<void> save(String owner, String entry, ItemDraft draft) =>
      _db.transaction(() async {
        final key = _key(entry);
        await remove(owner, entry);
        await _write(owner, key, _metadata(draft));
        for (final (index, photo) in draft.photos.indexed) {
          await _write(owner, '$key:$index', base64Encode(photo.bytes));
        }
      });

  String _metadata(ItemDraft draft) => jsonEncode({
    'form': draft.form,
    'photoNames': [for (final photo in draft.photos) photo.name],
  });

  @override
  Future<void> updateForm(String owner, String entry, ItemDraft draft) async {
    final updated =
        await (_db.update(_db.listingFeeds)..where(
              (row) => row.owner.equals(owner) & row.area.equals(_key(entry)),
            ))
            .write(ListingFeedsCompanion(payload: Value(_metadata(draft))));
    if (updated != 1) throw StateError('Item draft was removed during save');
  }

  @override
  Future<void> remove(String owner, String entry) {
    final key = _key(entry);
    return (_db.delete(_db.listingFeeds)..where(
          (row) =>
              row.owner.equals(owner) &
              (row.area.equals(key) | row.area.like('$key:%')),
        ))
        .go();
  }
}

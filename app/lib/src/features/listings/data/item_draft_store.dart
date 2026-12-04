import 'dart:convert';

import 'package:clock/clock.dart';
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

final itemDraftStoreProvider = Provider<ItemDraftStore>((ref) {
  final storage = ref.watch(authStorageProvider);
  return DriftItemDraftStore(
    ref.watch(appDatabaseProvider),
    canWrite: (owner) async {
      final session = storage.current?.sessionIdentity;
      return session != null &&
          await storage.cacheNamespace() == owner &&
          storage.current?.sessionIdentity == session;
    },
  );
});

final itemDraftSessionProvider = FutureProvider.autoDispose
    .family<(String, ItemDraft?)?, (String, Object)>((ref, route) async {
      final signedIn = ref.watch(authStatusProvider).value;
      if (signedIn != AuthenticationStatus.authenticated) return null;
      final store = ref.watch(itemDraftStoreProvider);
      final owner = await ref.watch(authStorageProvider).cacheNamespace();
      return (owner, await store.load(owner, route.$1));
    }, retry: (_, _) => null);

/// Uses the same session namespace and sign-out cleanup as private feeds.
/// Keep each photo in its own row so encoding never needs a single large
/// string for all the photos. The form and photo order commit together.
class DriftItemDraftStore implements ItemDraftStore {
  const DriftItemDraftStore(this._db, {this.canWrite});
  final AppDatabase _db;
  final Future<bool> Function(String owner)? canWrite;

  Future<void> _requireSession(String owner) async {
    if (await canWrite?.call(owner) == false) {
      throw StateError('Listing draft session ended');
    }
  }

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
        ListingFeed(
          owner: owner,
          area: key,
          payload: value,
          savedAt: clock.now(),
        ),
      );

  Stream<List<({String entry, String title})>> watchDrafts(String owner) =>
      (_db.select(_db.listingFeeds)
            ..where(
              (row) =>
                  row.owner.equals(owner) &
                  row.area.like('item-draft:%') &
                  row.area.like('item-draft:%:%').not(),
            )
            ..orderBy([(row) => OrderingTerm.desc(row.savedAt)]))
          .watch()
          .map(
            (rows) => [
              for (final row in rows)
                (
                  entry: row.area.substring('item-draft:'.length),
                  title: _draftTitle(row.payload),
                ),
            ],
          );

  String _draftTitle(String payload) {
    try {
      final json = jsonDecode(payload) as Map<String, Object?>;
      final form = json['form'] as Map<String, Object?>;
      return (form['title'] as String? ?? '').trim();
    } on FormatException {
      return '';
    } on TypeError {
      return '';
    }
  }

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
        await _requireSession(owner);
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
  Future<void> updateForm(String owner, String entry, ItemDraft draft) =>
      _db.transaction(() async {
        await _requireSession(owner);
        final updated =
            await (_db.update(_db.listingFeeds)..where(
                  (row) =>
                      row.owner.equals(owner) & row.area.equals(_key(entry)),
                ))
                .write(ListingFeedsCompanion(payload: Value(_metadata(draft))));
        if (updated != 1) {
          throw StateError('Item draft was removed during save');
        }
      });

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

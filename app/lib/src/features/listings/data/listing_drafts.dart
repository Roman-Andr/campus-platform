import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/database/app_database.dart';

enum ListingDraftKind { event, purchase, publication }

/// Session-local drafts share the snapshot table and its sign-out cleanup.
class ListingDrafts {
  ListingDrafts(this._db, this._owner);

  final AppDatabase _db;
  final String _owner;

  String _area(ListingDraftKind kind, String? id) =>
      'draft:${kind.name}:${id ?? 'new'}';

  Future<Map<String, Object?>?> load(ListingDraftKind kind, String? id) async {
    final row =
        await (_db.select(_db.listingFeeds)..where(
              (t) => t.owner.equals(_owner) & t.area.equals(_area(kind, id)),
            ))
            .getSingleOrNull();
    return row == null ? null : jsonDecode(row.payload) as Map<String, Object?>;
  }

  Future<void> save(
    ListingDraftKind kind,
    String? id,
    Map<String, Object?> draft,
  ) => _db
      .into(_db.listingFeeds)
      .insertOnConflictUpdate(
        ListingFeedsCompanion.insert(
          owner: _owner,
          area: _area(kind, id),
          payload: jsonEncode(draft),
        ),
      );

  Future<void> delete(ListingDraftKind kind, String? id) =>
      (_db.delete(_db.listingFeeds)..where(
            (t) => t.owner.equals(_owner) & t.area.equals(_area(kind, id)),
          ))
          .go();

  Future<Set<ListingDraftKind>> newDrafts() async {
    final table = _db.listingFeeds;
    final rows =
        await (_db.selectOnly(table)
              ..addColumns([table.area])
              ..where(
                table.owner.equals(_owner) &
                    table.area.isIn(
                      ListingDraftKind.values.map((kind) => _area(kind, null)),
                    ),
              ))
            .get();
    final areas = rows.map((row) => row.read(table.area)).toSet();
    return {
      for (final kind in ListingDraftKind.values)
        if (areas.contains(_area(kind, null))) kind,
    };
  }
}

final listingDraftsProvider = FutureProvider.autoDispose<ListingDrafts>((
  ref,
) async {
  final db = ref.watch(appDatabaseProvider);
  final auth = ref.watch(authStorageProvider);
  return ListingDrafts(db, await auth.cacheNamespace());
});

final newListingDraftsProvider =
    FutureProvider.autoDispose<Set<ListingDraftKind>>(
      (ref) async =>
          (await ref.watch(listingDraftsProvider.future)).newDrafts(),
    );

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/network_status.dart';
import '../auth/auth_session.dart';
import 'app_database.dart';

final offlineCacheDatabaseProvider = Provider<AppDatabase?>(
  (ref) => kIsWeb ? null : ref.watch(appDatabaseProvider),
);

/// Authorized native reads use the last successful response when disconnected.
Future<T> offlineSnapshot<T>(
  Ref ref,
  String key, {
  required Future<T> Function() fetch,
  required T Function(Map<String, Object?>) decode,
  required Map<String, Object?>? Function(T) encode,
  Future<T?> Function(String owner)? fallback,
}) async {
  final db = ref.watch(offlineCacheDatabaseProvider);
  if (db == null) return fetch();
  final auth = ref.watch(authStatusProvider.select((value) => value.value));
  final online = ref.watch(networkStatusProvider);
  if (auth != AuthenticationStatus.authenticated) return fetch();

  final storage = ref.read(authStorageProvider);
  final session = storage.current?.sessionIdentity;
  final owner = await storage.cacheNamespace();
  if (!ref.mounted || storage.current?.sessionIdentity != session) {
    throw const CancelledFailure();
  }
  final area = 'snapshot:$key';
  final rows = db.select(db.listingFeeds)
    ..where((row) => row.owner.equals(owner) & row.area.equals(area));

  Future<T> saved() async {
    final row = await rows.getSingleOrNull();
    if (row != null) {
      try {
        return decode(jsonDecode(row.payload) as Map<String, Object?>);
      } on FormatException {
        // The saved response predates the current API representation.
      } on TypeError {
        // Treat an incompatible response as a cache miss.
      }
    }
    final alternative = await fallback?.call(owner);
    if (alternative != null) return alternative;
    throw const NetworkFailure();
  }

  if (!online) return saved();
  late final T value;
  try {
    value = await fetch();
  } catch (error) {
    if (ApiFailure.from(error) is NetworkFailure) return saved();
    if (ref.mounted &&
        storage.current?.sessionIdentity == session &&
        switch (ApiFailure.from(error)) {
          ProblemFailure(status: 401 || 403 || 404 || 410) => true,
          _ => false,
        }) {
      await (db.delete(
        db.listingFeeds,
      )..where((row) => row.owner.equals(owner) & row.area.equals(area))).go();
    }
    rethrow;
  }
  if (ref.mounted && storage.current?.sessionIdentity == session) {
    final payload = encode(value);
    if (payload == null) {
      await (db.delete(
        db.listingFeeds,
      )..where((row) => row.owner.equals(owner) & row.area.equals(area))).go();
    } else {
      await db
          .into(db.listingFeeds)
          .insertOnConflictUpdate(
            ListingFeedsCompanion.insert(
              owner: owner,
              area: area,
              payload: jsonEncode(payload),
              savedAt: Value(clock.now()),
            ),
          );
    }
  }
  return value;
}

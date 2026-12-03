import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../domain/qr_document.dart';

enum OfflineQrOutcome { confirmed, alreadyConfirmed, rejected }

class OfflineQrConfirmationConflict implements Exception {
  const OfflineQrConfirmationConflict();
}

final offlineQrStoreProvider = Provider<OfflineQrStore>(
  (ref) => OfflineQrStore(ref.watch(appDatabaseProvider)),
);

/// Durable queue. The signed document stays opaque in Drift row diagnostics.
class OfflineQrStore {
  const OfflineQrStore(this._db);

  final AppDatabase _db;

  Stream<List<OfflineQrScanRow>> watch(String owner, (String, String) ids) =>
      (_db.select(_db.offlineQrScans)
            ..where(
              (row) =>
                  row.owner.equals(owner) &
                  row.listingId.equals(ids.$1) &
                  row.interactionId.equals(ids.$2),
            )
            ..orderBy([(row) => OrderingTerm.desc(row.issuedAt)]))
          .watch();

  Future<List<OfflineQrScanRow>> pending(String owner) =>
      (_db.select(_db.offlineQrScans)
            ..where((row) => row.owner.equals(owner) & row.outcome.isNull())
            ..orderBy([(row) => OrderingTerm.asc(row.issuedAt)]))
          .get();

  Future<void> enqueue(
    String owner,
    QrScanDocument document,
    OfflineQrPayload payload,
  ) => _db.transaction(() async {
    // A stable key distinguishes a rescan from a different body with the same
    // confirmation ID, even after a terminal outcome has cleared the body.
    final requestKey = const Uuid().v5(
      Namespace.url.value,
      '$owner:${document.encode()}',
    );
    final scans = _db.offlineQrScans;
    final existing =
        await (_db.select(scans)..where(
              (row) =>
                  row.owner.equals(owner) &
                  row.confirmationId.equals(payload.confirmationId),
            ))
            .getSingleOrNull();
    if (existing != null) {
      if (existing.idempotencyKey != requestKey) {
        throw const OfflineQrConfirmationConflict();
      }
      return;
    }
    await _db
        .into(scans)
        .insert(
          OfflineQrScansCompanion.insert(
            owner: owner,
            confirmationId: payload.confirmationId,
            listingId: payload.meeting.listingId.toLowerCase(),
            interactionId: payload.meeting.interactionId.toLowerCase(),
            action: payload.action.name,
            idempotencyKey: requestKey,
            issuedAt: payload.meeting.issuedAt,
            document: Value(document),
          ),
        );
  });

  Future<void> finish(
    OfflineQrScanRow scan,
    OfflineQrOutcome outcome, {
    String? problemCode,
  }) async {
    await (_db.update(_db.offlineQrScans)..where(
          (row) =>
              row.owner.equals(scan.owner) &
              row.confirmationId.equals(scan.confirmationId) &
              row.outcome.isNull(),
        ))
        .write(
          OfflineQrScansCompanion(
            document: const Value(null),
            outcome: Value(outcome.name),
            problemCode: Value(problemCode),
          ),
        );
  }

  Stream<List<((String, String), String)>> watchMeetings(String owner) {
    final prefix = _meetingPrefix(owner);
    return (_db.select(_db.preferences)
          ..where((row) => row.key.substr(1, prefix.length).equals(prefix))
          ..orderBy([(row) => OrderingTerm.asc(row.key)]))
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              (_meetingIds(row.key.substring(prefix.length)), row.value),
          ],
        );
  }

  static (String, String) _meetingIds(String suffix) {
    final parts = suffix.split('.');
    return (parts[0], parts[1]);
  }

  Stream<List<(String, String)>> watchScannedMeetings(String owner) {
    final scans = _db.offlineQrScans;
    final query = _db.selectOnly(scans, distinct: true)
      ..addColumns([scans.listingId, scans.interactionId])
      ..where(scans.owner.equals(owner));
    return query.watch().map(
      (rows) => [
        for (final row in rows)
          (row.read(scans.listingId)!, row.read(scans.interactionId)!),
      ],
    );
  }

  Future<void> removeMeeting(String owner, (String, String) ids) => (_db.delete(
    _db.preferences,
  )..where((row) => row.key.equals(_meetingKey(owner, ids)))).go();

  Future<String?> loadMeeting(String owner, (String, String) ids) async {
    return _load(_meetingKey(owner, ids));
  }

  Future<String?> loadPreparation(String owner) =>
      _load('offline_qr.preparation.$owner');

  Future<void> savePreparation(String owner, String value) =>
      _save('offline_qr.preparation.$owner', value);

  Future<String?> _load(String key) async {
    final row = await (_db.select(
      _db.preferences,
    )..where((row) => row.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> saveMeeting(String owner, (String, String) ids, String value) =>
      _save(_meetingKey(owner, ids), value);

  Future<void> _save(String key, String value) => _db
      .into(_db.preferences)
      .insertOnConflictUpdate(PreferenceRow(key: key, value: value));

  static String _meetingPrefix(String owner) => 'offline_qr.meeting.$owner.';

  static String _meetingKey(String owner, (String, String) ids) =>
      '${_meetingPrefix(owner)}${ids.$1}.${ids.$2}';
}

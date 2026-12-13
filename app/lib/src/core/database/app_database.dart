import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/qr/domain/qr_document.dart';
import 'app_database.steps.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// Local SQLite database of the client: offline cache, outgoing queue and
/// device preferences.
///
/// Schema changes must bump [schemaVersion], add a step to [migration] and
/// be exported with `dart run drift_dev make-migrations` (see README).
@DriftDatabase(
  tables: [
    Preferences,
    ListingFeeds,
    ChatDialogs,
    ChatMessages,
    ChatMessageTombstones,
    ChatOutbox,
    OfflineQrScans,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : this._(executor, Completer<bool>());

  AppDatabase._(QueryExecutor? executor, this._persistent)
    : _usesWebStorage = kIsWeb && executor == null,
      super(executor ?? _openDefault(_persistent));

  final Completer<bool> _persistent;
  final bool _usesWebStorage;
  Future<bool>? _feedCacheAvailable;

  /// Drift can use transient SQLite for preferences and live chat when the
  /// browser denies both OPFS and IndexedDB. In that case skip feed caching.
  Future<bool> get feedCacheAvailable => _feedCacheAvailable ??= _usesWebStorage
      ? _detectPersistentStorage()
      : Future.value(true);

  Future<bool> _detectPersistentStorage() async {
    try {
      await customSelect('SELECT 1').get();
      return await _persistent.future;
    } on Object {
      return false;
    }
  }

  static const databaseName = 'campus';

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: stepByStep(
      from1To2: (m, schema) => m.createTable(schema.listingFeeds),
      from2To3: (m, schema) async {
        await m.createTable(schema.chatDialogs);
        await m.createTable(schema.chatMessages);
        await m.createTable(schema.chatOutbox);
      },
      from3To4: (m, schema) async {
        await m.createTable(schema.chatMessageTombstones);
        await m.addColumn(schema.chatMessages, schema.chatMessages.version);
        await m.addColumn(schema.chatMessages, schema.chatMessages.replyToId);
        await m.addColumn(
          schema.chatMessages,
          schema.chatMessages.replyToPayload,
        );
        await m.addColumn(schema.chatMessages, schema.chatMessages.photoIds);
        await m.addColumn(
          schema.chatMessages,
          schema.chatMessages.quoteRevision,
        );
        await m.addColumn(schema.chatOutbox, schema.chatOutbox.replyToId);
        await m.addColumn(schema.chatOutbox, schema.chatOutbox.replyToPayload);
        await m.addColumn(schema.chatOutbox, schema.chatOutbox.quoteRevision);
        await m.addColumn(schema.chatOutbox, schema.chatOutbox.photoIds);
      },
      from4To5: (m, schema) => m.createTable(schema.offlineQrScans),
      from5To6: (m, schema) =>
          m.addColumn(schema.listingFeeds, schema.listingFeeds.savedAt),
      from6To7: (m, schema) async {
        await m.addColumn(schema.chatMessages, schema.chatMessages.documents);
        await m.addColumn(schema.chatOutbox, schema.chatOutbox.documentIds);
      },
      from7To8: (m, schema) =>
          m.addColumn(schema.chatMessages, schema.chatMessages.forwarded),
      from8To9: (m, schema) async {
        await m.addColumn(schema.chatMessages, schema.chatMessages.voiceId);
        await m.addColumn(schema.chatMessages, schema.chatMessages.voiceFrames);
      },
    ),
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Native storage is shared by successive sessions on the installation.
  Future<void> clearPrivateData() => transaction(() async {
    await delete(listingFeeds).go();
    await delete(chatDialogs).go();
    await delete(chatMessages).go();
    await delete(chatMessageTombstones).go();
    await delete(chatOutbox).go();
    await delete(offlineQrScans).go();
    await (delete(
      preferences,
    )..where((row) => row.key.substr(1, 11).equals('offline_qr.'))).go();
  });

  static QueryExecutor _openDefault(Completer<bool> persistent) =>
      driftDatabase(
        name: databaseName,
        web: DriftWebOptions(
          sqlite3Wasm: Uri.parse('sqlite3.wasm'),
          driftWorker: Uri.parse('drift_worker.js'),
          onResult: (result) => persistent.complete(
            result.chosenImplementation.storageApi != null,
          ),
        ),
      );
}

/// The app-wide database. Overridden with an in-memory database in tests.
@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
}

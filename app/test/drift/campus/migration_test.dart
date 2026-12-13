import 'package:campus/src/core/database/app_database.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  test('current schema version is exported to drift_schemas/', () {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    expect(
      GeneratedHelper.versions.last,
      database.schemaVersion,
      reason: 'Run `dart run drift_dev make-migrations` after a schema change.',
    );
  });

  test('fresh install creates the exported schema of its version', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    // Runs onCreate on an empty database and compares the result with
    // drift_schemas/: catches schema changes that were not exported.
    await verifier.migrateAndValidate(database, database.schemaVersion);
    final userVersion = await database
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(userVersion.read<int>('user_version'), database.schemaVersion);
  });

  test('v5 cache and draft payloads survive without a fabricated timestamp', () async {
    final schema = await verifier.schemaAt(5);
    final database = AppDatabase(schema.newConnection());
    addTearDown(database.close);
    schema.rawDatabase.execute(
      "INSERT INTO listing_feeds VALUES ('owner', 'item-draft:giveaway', '{}')",
    );
    await verifier.migrateAndValidate(database, 6);
    final row = await database.select(database.listingFeeds).getSingle();
    expect(row.area, 'item-draft:giveaway');
    expect(row.payload, '{}');
    expect(row.savedAt, isNull);
  });

  test('v6 chat drafts and history remain valid with no documents', () async {
    final schema = await verifier.schemaAt(6);
    final database = AppDatabase(schema.newConnection());
    addTearDown(database.close);
    schema.rawDatabase.execute(
      'INSERT INTO chat_messages '
      '(owner,chat_id,client_id,server_id,sequence,sender_id,body,created_at) '
      "VALUES ('owner','chat','local','server',1,'sender','old text','2026-11-14T12:00:00.000Z')",
    );
    schema.rawDatabase.execute(
      'INSERT INTO chat_outbox '
      '(owner,chat_id,client_id,idempotency_key,body,created_at) '
      "VALUES ('owner','chat','pending','key','old draft','2026-11-14T12:00:00.000Z')",
    );
    await verifier.migrateAndValidate(database, database.schemaVersion);
    final history = await database.select(database.chatMessages).getSingle();
    final draft = await database.select(database.chatOutbox).getSingle();
    expect(history.body, 'old text');
    expect(history.createdAt.toUtc(), DateTime.utc(2026, 11, 14, 12));
    expect(draft.createdAt.toUtc(), DateTime.utc(2026, 11, 14, 12));
    expect(history.documents, isNull);
    expect(history.voiceId, isNull);
    expect(history.voiceFrames, isNull);
    expect(draft.body, 'old draft');
    expect(draft.documentIds, isNull);
  });

  test('v7 keeps chat documents and defaults the forwarded marker to false', () async {
    final schema = await verifier.schemaAt(7);
    final database = AppDatabase(schema.newConnection());
    addTearDown(database.close);
    schema.rawDatabase.execute(
      'INSERT INTO chat_messages '
      '(owner,chat_id,client_id,server_id,sequence,sender_id,body,created_at,documents) '
      "VALUES ('owner','chat','local','server',1,'sender','old text','2026-11-14T12:00:00.000Z', '[{}]')",
    );
    schema.rawDatabase.execute(
      'INSERT INTO chat_outbox '
      '(owner,chat_id,client_id,idempotency_key,body,created_at,document_ids) '
      "VALUES ('owner','chat','pending','key','old draft','2026-11-14T12:00:00.000Z', '[]')",
    );
    await verifier.migrateAndValidate(database, database.schemaVersion);
    final history = await database.select(database.chatMessages).getSingle();
    final draft = await database.select(database.chatOutbox).getSingle();
    expect(history.body, 'old text');
    expect(history.documents, '[{}]');
    expect(history.forwarded, isFalse);
    expect(draft.body, 'old draft');
    expect(draft.documentIds, '[]');
  });

  // Every exported version must upgrade to every later one.
  group('upgrade', () {
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      for (final toVersion in versions.skip(i + 1)) {
        test('from v$fromVersion to v$toVersion', () async {
          final schema = await verifier.schemaAt(fromVersion);
          final database = AppDatabase(schema.newConnection());
          addTearDown(database.close);

          await verifier.migrateAndValidate(database, toVersion);
        });
      }
    }
  });
}

import 'package:drift/drift.dart';

import '../../features/qr/domain/qr_document.dart';

/// Device-local key-value preferences such as the interface language and
/// theme. Values are stored as text; each feature owns its keys.
@DataClassName('PreferenceRow')
class Preferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Server feed snapshots, partitioned by local session and scope.
class ListingFeeds extends Table {
  TextColumn get owner => text()();
  TextColumn get area => text()();
  TextColumn get payload => text()();

  DateTimeColumn get savedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {owner, area};
}

/// Dialog rows of the signed-in account, as the API returned them.
///
/// The payload is the whole `ChatOutput`, so the list opens offline with the
/// last known participants and last message. Rows are scoped by the local
/// session owner and never shown to another account.
@DataClassName('ChatDialogRow')
class ChatDialogs extends Table {
  TextColumn get owner => text()();
  TextColumn get chatId => text()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get payload => text()();

  @override
  Set<Column<Object>> get primaryKey => {owner, chatId};
}

/// Server messages kept per account and chat for an offline history.
///
/// The server sequence is the authoritative order; the client UUID links a
/// stored message to its outgoing queue row, so a response lost after the
/// server committed the message does not show it twice.
///
/// [version] and [replyToPayload] are the server snapshots. An edit does not
/// take a new sequence, so a version is what tells a stale copy from the
/// current one; the quote snapshot is stored per message because the server
/// never exposes a hidden revision of a deleted message.
@DataClassName('ChatMessageRow')
class ChatMessages extends Table {
  TextColumn get owner => text()();
  TextColumn get chatId => text()();
  TextColumn get clientId => text()();
  TextColumn get serverId => text()();
  IntColumn get sequence => integer()();
  TextColumn get senderId => text()();
  TextColumn get body => text()();
  BoolColumn get forwarded => boolean().withDefault(const Constant(false))();
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get replyToId => text().nullable()();

  /// `QuoteOutput` of the quoted message, as returned with this message.
  TextColumn get replyToPayload => text().nullable()();

  /// Ready photo ids of the message, in display order, as a JSON array.
  TextColumn get photoIds => text().nullable()();

  /// Ordered authorized document metadata, as JSON (never document bytes).
  TextColumn get documents => text().nullable()();

  // Only opaque IDs and bounded frame counts; audio never goes to SQLite.
  TextColumn get voiceId => text().nullable()();
  IntColumn get voiceFrames => integer().nullable()();

  /// Local revision of [replyToPayload].
  ///
  /// A reply keeps its own server version when the quoted message is edited
  /// or deleted, so a delayed page with the same version could otherwise
  /// restore the old quote text. Every authoritative quote update gets a
  /// newer local revision; a page response only replaces the snapshot when
  /// its request started after that revision.
  IntColumn get quoteRevision => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {owner, chatId, clientId};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {owner, chatId, sequence},
  ];
}

/// Deleted messages that must never be written back by a delayed response.
///
/// A page request that started before an edit or a deletion can finish
/// later with an older snapshot. The version guard of [ChatMessages] drops
/// an older edit; this row is what stops a deleted message from reappearing,
/// because a deletion changes no sequence and leaves no message row.
@DataClassName('ChatMessageTombstoneRow')
class ChatMessageTombstones extends Table {
  TextColumn get owner => text()();
  TextColumn get chatId => text()();
  TextColumn get messageId => text()();
  IntColumn get sequence => integer()();
  IntColumn get version => integer().withDefault(const Constant(0))();
  DateTimeColumn get deletedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {owner, chatId, messageId};
}

/// Durable outgoing queue of chat messages.
///
/// A row is written before the first attempt, so the message survives a
/// restart, a lost network and a lost response. The client UUID and the
/// idempotency key are generated once and reused by every retry. Until the
/// server confirms the message, the row stays here; a terminal refusal marks
/// it `failed` instead of pretending it was delivered.
@DataClassName('ChatOutboxRow')
class ChatOutbox extends Table {
  TextColumn get owner => text()();
  TextColumn get chatId => text()();
  TextColumn get clientId => text()();
  TextColumn get idempotencyKey => text()();
  TextColumn get body => text()();
  TextColumn get replyToId => text().nullable()();

  /// Quote shown above the pending text; the server validates only the id.
  TextColumn get replyToPayload => text().nullable()();

  /// Local revision of [replyToPayload]; a delivery compares it with the
  /// revision captured when the send request started.
  IntColumn get quoteRevision => integer().withDefault(const Constant(0))();

  /// Ready photo ids chosen before the first attempt, as a JSON array.
  TextColumn get photoIds => text().nullable()();

  /// Ready document identifiers, ordered and immutable after enqueue.
  TextColumn get documentIds => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get failure => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {owner, chatId, clientId};

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {owner, idempotencyKey},
  ];
}

/// Offline QR scans, scoped to the local authenticated session. The request
/// body is cleared atomically when a server outcome is recorded.
@DataClassName('OfflineQrScanRow')
class OfflineQrScans extends Table {
  TextColumn get owner => text()();
  TextColumn get confirmationId => text()();
  TextColumn get listingId => text()();
  TextColumn get interactionId => text()();
  TextColumn get action => text()();
  TextColumn get idempotencyKey => text()();
  DateTimeColumn get issuedAt => dateTime()();
  TextColumn get document =>
      text().map(const QrDocumentConverter()).nullable()();
  TextColumn get outcome => text().nullable()();
  TextColumn get problemCode => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {owner, confirmationId};
}

class QrDocumentConverter extends TypeConverter<QrScanDocument, String> {
  const QrDocumentConverter();

  @override
  QrScanDocument fromSql(String fromDb) => QrScanDocument.fromEncoded(fromDb)!;

  @override
  String toSql(QrScanDocument value) => value.encode();
}

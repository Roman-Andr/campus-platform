import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show Options;
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../domain/loan.dart';

/// The exact create request survives a timeout, a lost response and restart.
class ItemCreateAttempt {
  ItemCreateAttempt.start(this.fields)
    : key = const Uuid().v7(),
      startedAt = clock.now();

  ItemCreateAttempt.fromJson(Map<String, Object?> json)
    : fields = GiveawayInput.fromJson(json['fields'] as Map<String, Object?>),
      key = json['key'] as String,
      startedAt = DateTime.parse(json['startedAt'] as String);

  final GiveawayInput fields;
  final String key;
  final DateTime startedAt;

  static const _retryWindow = Duration(
    hours: int.fromEnvironment(
      'CAMPUS_IDEMPOTENCY_KEY_TTL_HOURS',
      defaultValue: 24,
    ),
  );

  bool get expired => !clock.now().isBefore(startedAt.add(_retryWindow));

  Map<String, Object?> toJson() => {
    'fields': fields.toJson(),
    'key': key,
    'startedAt': startedAt.toIso8601String(),
  };
}

/// Keeps request identity and the committed listing for one open editor.
class ItemEditorSubmission {
  final _keys = <String, String>{};
  ItemEditorSubmission({this.listingId});

  String? listingId;
  String? _lastPhotoOrder;
  int _photoOrderRevision = 0;

  bool get listingCommitted => listingId != null;

  Options _options(String operation, Map<String, Object?> body) {
    final intent = jsonEncode([operation, body]);
    return Options(
      headers: {
        idempotencyKeyHeader: _keys.putIfAbsent(intent, const Uuid().v7),
      },
    );
  }

  Future<void> save({
    required CampusApi api,
    required String kind,
    required GiveawayInput fields,
    required String? exchangeTerms,
    required int loanDays,
    required ListingOutput? initial,
    required List<String> photoIds,
    required bool photosChanged,
    String? createKey,
    int? initialVersion,
    Future<void> Function()? checkpointListing,
  }) async {
    if (listingId == null) {
      final listing = await _saveListing(
        api,
        kind,
        fields,
        exchangeTerms,
        loanDays,
        initial,
        createKey,
        initialVersion,
      );
      listingId = listing.id;
    }
    await checkpointListing?.call();
    // An earlier order may have reached the server even if its reply was lost.
    if (photosChanged || _lastPhotoOrder != null) {
      final order = PhotoOrder(fileIds: photoIds);
      final orderIntent = jsonEncode(photoIds);
      if (_lastPhotoOrder != orderIntent) {
        _lastPhotoOrder = orderIntent;
        _photoOrderRevision++;
      }
      await api.photos.setListingPhotos(
        listingId: listingId!,
        body: order,
        options: _options('photos:$_photoOrderRevision', order.toJson()),
      );
    }
  }

  Options _createOptions(String? key, String kind, Map<String, Object?> body) =>
      key == null
      ? _options(kind, body)
      : Options(headers: {idempotencyKeyHeader: key});

  Future<ListingOutput> _saveListing(
    CampusApi api,
    String kind,
    GiveawayInput fields,
    String? exchangeTerms,
    int loanDays,
    ListingOutput? initial,
    String? createKey,
    int? initialVersion,
  ) {
    if (initial != null) {
      final edit = ListingEdit(
        title: fields.title,
        description: fields.description,
        exchangeTerms: exchangeTerms,
        trustMinCompleted:
            (fields.trustMinCompleted ?? 0) == initial.trustMinCompleted
            ? null
            : fields.trustMinCompleted ?? 0,
        trustNoUncontestedNoShows:
            (fields.trustNoUncontestedNoShows ?? false) ==
                initial.trustNoUncontestedNoShows
            ? null
            : fields.trustNoUncontestedNoShows ?? false,
        categoryId: fields.categoryId,
        version: initialVersion ?? initial.version,
      );
      return api.listings.editListing(
        listingId: initial.id,
        body: edit,
        options: _options('edit', edit.toJson()),
      );
    }
    if (kind == loanKind) {
      final loan = LoanInput(
        title: fields.title,
        description: fields.description,
        trustMinCompleted: fields.trustMinCompleted,
        trustNoUncontestedNoShows: fields.trustNoUncontestedNoShows,
        visibility: fields.visibility,
        audience: fields.audience,
        categoryId: fields.categoryId,
        draft: fields.draft,
        loanDays: loanDays,
      );
      return api.listings.publishLoan(
        body: loan,
        options: _createOptions(createKey, kind, loan.toJson()),
      );
    }
    if (kind == 'exchange') {
      final exchange = ExchangeInput(
        title: fields.title,
        description: fields.description,
        exchangeTerms: exchangeTerms,
        trustMinCompleted: fields.trustMinCompleted,
        trustNoUncontestedNoShows: fields.trustNoUncontestedNoShows,
        visibility: fields.visibility,
        audience: fields.audience,
        categoryId: fields.categoryId,
        draft: fields.draft,
      );
      return api.listings.publishExchange(
        body: exchange,
        options: _createOptions(createKey, kind, exchange.toJson()),
      );
    }
    return api.listings.publishGiveaway(
      body: fields,
      options: _createOptions(createKey, kind, fields.toJson()),
    );
  }
}

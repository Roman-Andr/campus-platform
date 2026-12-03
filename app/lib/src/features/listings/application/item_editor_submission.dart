import 'dart:convert';

import 'package:dio/dio.dart' show Options;
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../domain/loan.dart';

/// Keeps request identity and the committed listing for one open editor.
class ItemEditorSubmission {
  final _keys = <String, String>{};
  ListingOutput? _committed;
  String? _lastPhotoOrder;
  int _photoOrderRevision = 0;

  bool get listingCommitted => _committed != null;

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
  }) async {
    final listing = _committed ??= await _saveListing(
      api,
      kind,
      fields,
      exchangeTerms,
      loanDays,
      initial,
    );
    // An earlier order may have reached the server even if its reply was lost.
    if (photosChanged || _lastPhotoOrder != null) {
      final order = PhotoOrder(fileIds: photoIds);
      final orderIntent = jsonEncode(photoIds);
      if (_lastPhotoOrder != orderIntent) {
        _lastPhotoOrder = orderIntent;
        _photoOrderRevision++;
      }
      await api.photos.setListingPhotos(
        listingId: listing.id,
        body: order,
        options: _options('photos:$_photoOrderRevision', order.toJson()),
      );
    }
  }

  Future<ListingOutput> _saveListing(
    CampusApi api,
    String kind,
    GiveawayInput fields,
    String? exchangeTerms,
    int loanDays,
    ListingOutput? initial,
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
        version: initial.version,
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
        options: _options(kind, loan.toJson()),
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
        options: _options(kind, exchange.toJson()),
      );
    }
    return api.listings.publishGiveaway(
      body: fields,
      options: _options(kind, fields.toJson()),
    );
  }
}

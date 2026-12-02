import 'dart:convert';

import 'package:dio/dio.dart' show Options;
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../domain/loan.dart';

/// Keeps request identity and the committed listing for one open editor.
class ItemEditorSubmission {
  final _keys = <String, String>{};
  ListingOutput? committed;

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
    required int loanDays,
    required ListingOutput? initial,
    required List<String>? photoIds,
  }) async {
    final listing = committed ??= await _saveListing(
      api,
      kind,
      fields,
      loanDays,
      initial,
    );
    if (photoIds != null) {
      final order = PhotoOrder(fileIds: photoIds);
      await api.photos.setListingPhotos(
        listingId: listing.id,
        body: order,
        options: _options('photos', order.toJson()),
      );
    }
  }

  Future<ListingOutput> _saveListing(
    CampusApi api,
    String kind,
    GiveawayInput fields,
    int loanDays,
    ListingOutput? initial,
  ) {
    if (initial != null) {
      final edit = ListingEdit(
        title: fields.title,
        description: fields.description,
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
    final options = _options(kind, fields.toJson());
    return kind == 'exchange'
        ? api.listings.publishExchange(body: fields, options: options)
        : api.listings.publishGiveaway(body: fields, options: options);
  }
}

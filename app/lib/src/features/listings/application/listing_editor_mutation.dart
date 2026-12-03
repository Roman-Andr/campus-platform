import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;

bool isListingVersionConflict(Object error) => switch (ApiFailure.from(error)) {
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingVersionConflict),
  ) =>
    true,
  _ => false,
};

/// Reuses the request identity for a retry with the same serialized draft.
class ListingEditorMutation {
  ListingEditorMutation(this._draftIdentity, this._checkpoint);

  final String Function() _draftIdentity;
  final Future<void> Function() _checkpoint;

  Future<void> save(
    Object body,
    Future<ListingOutput> Function(Options options) send,
  ) async {
    final intent = jsonEncode(body);
    final key = const Uuid().v5(_draftIdentity(), intent);
    await _checkpoint();
    await send(Options(headers: {idempotencyKeyHeader: key}));
  }
}

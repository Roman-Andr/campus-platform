import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';

bool isListingVersionConflict(Object error) => switch (ApiFailure.from(error)) {
  ProblemFailure(
    code: ProblemCodeKnown(value: ProblemCodeValue.listingVersionConflict),
  ) =>
    true,
  _ => false,
};

/// Reuses the request identity for a retry with the same serialized draft.
class ListingEditorMutation {
  ListingEditorMutation([this._draftIdentity]);

  final String? Function()? _draftIdentity;
  final _keys = MutationKeys();

  Future<void> save(
    Object body,
    Future<ListingOutput> Function(Options options) send,
  ) async {
    final intent = jsonEncode(body);
    final draft = _draftIdentity?.call();
    final key = draft == null
        ? _keys.of(intent)
        : const Uuid().v5(draft, intent);
    await send(Options(headers: {idempotencyKeyHeader: key}));
    _keys.done(intent);
  }
}

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/auth/auth_session.dart';

final disputeProvider = FutureProvider.autoDispose
    .family<DisputeDetailOut, String>((ref, id) {
      ref.watch(authStatusProvider);
      return ref.watch(campusApiProvider).disputes.getMyDispute(disputeId: id);
    }, retry: (_, _) => null);

final interactionDisputesProvider = FutureProvider.autoDispose
    .family<PageDisputeSummaryOut, (String, String)>((ref, ids) {
      ref.watch(authStatusProvider);
      return ref
          .watch(campusApiProvider)
          .disputes
          .listMyDisputes(listingId: ids.$1, interactionId: ids.$2);
    }, retry: (_, _) => null);

/// A response lost after the server commits can be recovered by resending the
/// same payload and key. Editing the payload starts a different intent.
class DisputeSubmission {
  DisputeSubmission(this._api);

  final DisputesClient _api;
  final _keys = MutationKeys();

  Future<DisputeDetailOut> send(DisputeOpenInput input) async {
    final intent = jsonEncode(input.toJson());
    final result = await _api.openMyDispute(
      body: input,
      options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
    );
    _keys.done(intent);
    return result;
  }
}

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

  Future<DisputeDetailOut> send(DisputeOpenInput input) => _send(
    jsonEncode(input.toJson()),
    (options) => _api.openMyDispute(body: input, options: options),
  );

  Future<EventNoShowOutput> sendEvent(
    EventNoShowsClient api, {
    required String listingId,
    required EventDisputeOpenInput input,
  }) => _send(
    'event:$listingId:${jsonEncode(input.toJson())}',
    (options) => api.disputeEventNoShowEndpoint(
      listingId: listingId,
      body: input,
      options: options,
    ),
  );

  Future<T> _send<T>(
    String intent,
    Future<T> Function(Options options) request,
  ) async {
    final result = await request(
      Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
    );
    _keys.done(intent);
    return result;
  }
}

final disputeAttachmentProvider = FutureProvider.autoDispose
    .family<DisputePhotoOut, (String, String)>((ref, ids) {
      ref.watch(authStatusProvider);
      return ref
          .watch(campusApiProvider)
          .disputes
          .getMyDisputeAttachment(disputeId: ids.$1, fileId: ids.$2);
    }, retry: (_, _) => null);

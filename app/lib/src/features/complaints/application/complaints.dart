import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';

final complaintReasonsProvider = FutureProvider.autoDispose
    .family<List<PublicComplaintReasonOut>, String>(
      (ref, language) async =>
          (await ref.watch(campusApiProvider).moderation.listComplaintReasons())
              .items,
      retry: (_, _) => null,
    );

final myComplaintsProvider = FutureProvider.autoDispose
    .family<PageComplaintOut, ({String accountId, String? cursor})>(
      (ref, page) => ref
          .watch(campusApiProvider)
          .complaints
          .listMyComplaints(cursor: page.cursor),
      retry: (_, _) => null,
    );

final myHiddenContentProvider = FutureProvider.autoDispose
    .family<List<HiddenContentOut>, ({String accountId, String language})>(
      (ref, scope) async =>
          (await ref.watch(campusApiProvider).complaints.listMyHiddenContent())
              .items,
      retry: (_, _) => null,
    );

/// One form's submissions. A retry preserves the request identity even if
/// the shared transport has already used up its automatic retries.
class ComplaintSubmission {
  ComplaintSubmission(this._api, {MutationKeys? keys})
    : _keys = keys ?? MutationKeys();

  final ComplaintsClient _api;
  final MutationKeys _keys;

  Future<ComplaintOut> send(ComplaintInput input) async {
    final intent = jsonEncode(input.toJson());
    final complaint = await _api.fileMyComplaint(
      body: input,
      options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
    );
    _keys.done(intent);
    return complaint;
  }
}

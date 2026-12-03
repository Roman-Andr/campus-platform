import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/auth/auth_session.dart';

typedef AppealSources = ({
  AppealTarget? target,
  String? objectId,
  String? caseId,
});

final appealSourcesProvider = FutureProvider.autoDispose
    .family<PageAppealSourceOutput, ({AppealSources filter, String? cursor})>((
      ref,
      request,
    ) async {
      final (api, cancel) = _request(ref);
      final filter = request.filter;
      var cursor = request.cursor;
      while (true) {
        final page = await api.listMyAppealSources(
          cursor: cursor,
          cancelToken: cancel,
        );
        final items = [
          for (final source in page.items)
            if ((filter.target == null || filter.target == source.target) &&
                (filter.objectId == null ||
                    filter.objectId == source.objectId) &&
                (filter.caseId == null ||
                    filter.caseId == source.complaintCaseId))
              source,
        ];
        if (items.isNotEmpty || page.nextPage == null) {
          return PageAppealSourceOutput(items: items, nextPage: page.nextPage);
        }
        cursor = page.nextPage;
      }
    }, retry: (_, _) => null);

final appealSourceProvider = FutureProvider.autoDispose
    .family<AppealSourceOutput, String>((ref, id) {
      final (api, cancel) = _request(ref);
      return api.getMyAppealSource(decisionId: id, cancelToken: cancel);
    }, retry: (_, _) => null);

final myAppealProvider = FutureProvider.autoDispose
    .family<AppealOutput, String>((ref, id) {
      final (api, cancel) = _request(ref);
      return api.getMyAppeal(appealId: id, cancelToken: cancel);
    }, retry: (_, _) => null);

(AppealsClient, CancelToken) _request(Ref ref) {
  ref.watch(authStatusProvider.select((status) => status.value));
  final cancel = CancelToken();
  ref.onDispose(cancel.cancel);
  return (ref.watch(campusApiProvider).appeals, cancel);
}

class AppealSubmission {
  AppealSubmission(this._api, {MutationKeys? keys})
    : _keys = keys ?? MutationKeys();

  final AppealsClient _api;
  final MutationKeys _keys;

  Future<AppealOutput> send(
    AppealInput input, {
    CancelToken? cancelToken,
  }) async {
    final intent = jsonEncode(input.toJson());
    final appeal = await _api.submitAppeal(
      body: input,
      cancelToken: cancelToken,
      options: Options(headers: {idempotencyKeyHeader: _keys.of(intent)}),
    );
    _keys.done(intent);
    return appeal;
  }
}

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';

final assistantQuotesApiProvider = Provider<AssistantQuotesApi>(
  (ref) => AssistantQuotesApi(ref.watch(campusApiProvider).assistant),
);

class AssistantQuotesApi {
  const AssistantQuotesApi(this._client);

  final AssistantClient _client;

  Future<AssistantQuoteFragments> fragments({
    required String conversationId,
    required String turnId,
    required CancelToken cancel,
  }) => _client.listAssistantQuoteFragments(
    conversationId: conversationId,
    turnId: turnId,
    cancelToken: cancel,
  );
}

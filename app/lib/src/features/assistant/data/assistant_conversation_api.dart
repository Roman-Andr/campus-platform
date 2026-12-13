import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';

final assistantConversationApiProvider = Provider<AssistantConversationApi>(
  (ref) => AssistantConversationApi(ref.watch(campusApiProvider).assistant),
);

class AssistantConversationApi {
  const AssistantConversationApi(this._client);

  final AssistantClient _client;

  Future<PageAssistantConversationOutput> list(
    CancelToken cancel, {
    String? query,
    String? cursor,
  }) => _client.listAssistantConversations(
    q: query,
    cursor: cursor,
    cancelToken: cancel,
  );

  Future<AssistantConversationOutput> create(String key, CancelToken cancel) =>
      _client.createAssistantConversation(
        options: _mutation(key),
        cancelToken: cancel,
      );

  Future<AssistantConversationOutput> branch({
    required String conversationId,
    required String turnId,
    required String key,
    required CancelToken cancel,
    String? title,
  }) => _client.branchAssistantConversation(
    conversationId: conversationId,
    body: AssistantBranchRequest(turnId: turnId, title: title),
    options: _mutation(key),
    cancelToken: cancel,
  );

  Future<void> rename(
    String id,
    String title,
    String key,
    CancelToken cancel,
  ) => _client.renameAssistantConversation(
    conversationId: id,
    body: AssistantConversationTitle(title: title),
    options: _mutation(key),
    cancelToken: cancel,
  );

  Future<void> delete(String id, String key, CancelToken cancel) =>
      _client.deleteAssistantConversation(
        conversationId: id,
        options: _mutation(key),
        cancelToken: cancel,
      );

  Options _mutation(String key) =>
      Options(headers: {idempotencyKeyHeader: key});
}

import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';

final assistantPinsApiProvider = Provider<AssistantPinsApi>(
  (ref) => AssistantPinsApi(ref.watch(campusApiProvider).assistant),
);

class AssistantPinsApi {
  const AssistantPinsApi(this._client);

  final AssistantClient _client;

  Future<AssistantHistory> jump(
    AssistantPin pin,
    CancelToken cancel, {
    String? conversationId,
  }) => _client.listAssistantMessages(
    anchor: pin.turnId,
    conversationId: conversationId,
    cancelToken: cancel,
  );

  Future<AssistantPins> setPinned(
    String turnId,
    AssistantMessagePart part,
    bool pinned,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) {
    final options = Options(headers: {idempotencyKeyHeader: key})
      ..disableRetry = true;
    return pinned
        ? _client.pinAssistantMessage(
            turnId: turnId,
            part: part,
            conversationId: conversationId,
            options: options,
            cancelToken: cancel,
          )
        : _client.unpinAssistantMessage(
            turnId: turnId,
            part: part,
            conversationId: conversationId,
            options: options,
            cancelToken: cancel,
          );
  }
}

import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import 'assistant_api.dart';

final temporaryAssistantApiProvider = Provider<TemporaryAssistantApi>(
  (ref) => TemporaryAssistantApi(ref.watch(campusApiProvider).assistant),
);

class TemporaryAssistantApi {
  const TemporaryAssistantApi(this._client);

  final AssistantClient _client;

  Future<AssistantTemporaryOptions> options(CancelToken cancel) =>
      _client.getTemporaryAssistantOptions(cancelToken: cancel);

  Stream<AssistantUpdate> send(
    String text,
    String key,
    List<AssistantTemporaryContext> history,
    CancelToken cancel,
  ) => decodeAssistantFrames(
    _client.sendTemporaryAssistantMessage(
      body: AssistantTemporaryInput(text: text, history: history),
      options: Options(headers: {idempotencyKeyHeader: key})
        ..disableRetry = true,
      cancelToken: cancel,
    ),
  );
}

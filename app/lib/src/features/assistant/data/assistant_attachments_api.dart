import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';

final assistantAttachmentsApiProvider = Provider<AssistantAttachmentsApi>(
  (ref) => AssistantAttachmentsApi(ref.watch(campusApiProvider).assistant),
);

class AssistantAttachmentsApi {
  const AssistantAttachmentsApi(this._client);

  final AssistantClient _client;

  Future<PageAssistantRetainedPhoto> list(
    String conversationId,
    CancelToken cancel, {
    String? cursor,
  }) => _client.listAssistantPhotos(
    conversationId: conversationId,
    cursor: cursor,
    cancelToken: cancel,
  );

  Future<AssistantPhotoOutput> photo(
    String conversationId,
    String photoId,
    CancelToken cancel,
  ) => _client.getAssistantPhoto(
    conversationId: conversationId,
    photoId: photoId,
    cancelToken: cancel,
  );
}

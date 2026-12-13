import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';

final assistantBookmarksApiProvider = Provider<AssistantBookmarksApi>(
  (ref) => AssistantBookmarksApi(ref.watch(campusApiProvider).assistant),
);

class AssistantBookmarksApi {
  const AssistantBookmarksApi(this._client);

  final AssistantClient _client;

  Future<PageAssistantBookmarkOutput> list(
    CancelToken cancel, {
    String? cursor,
  }) => _client.listAssistantBookmarks(cursor: cursor, cancelToken: cancel);

  Future<AssistantBookmarkOutput> save(
    String turnId,
    AssistantBookmarkPart part,
    String? label,
    String key,
    CancelToken cancel,
  ) => _client.saveAssistantBookmark(
    turnId: turnId,
    part: part,
    body: AssistantBookmarkLabel(label: label),
    cancelToken: cancel,
    options: Options(headers: {idempotencyKeyHeader: key})..disableRetry = true,
  );

  Future<void> remove(
    AssistantBookmarkOutput bookmark,
    String key,
    CancelToken cancel,
  ) => _client.deleteAssistantBookmark(
    turnId: bookmark.turnId,
    part: bookmark.part,
    cancelToken: cancel,
    options: Options(headers: {idempotencyKeyHeader: key})..disableRetry = true,
  );
}

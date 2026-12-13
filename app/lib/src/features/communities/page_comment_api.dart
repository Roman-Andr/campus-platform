import 'package:dio/dio.dart';

import '../../core/api/api_client.dart';
import '../../core/api/interceptors.dart';
import '../../core/api/private_document_request.dart';
import 'page_comment_thread.dart';

final class PageCommentApi {
  const PageCommentApi(this._client);

  final CommunityPagesClient _client;
  static const _budget = Duration(seconds: 15);

  Future<PageCommentPage> read(
    PageCommentScope scope,
    int offset,
    int limit,
    CancelToken cancel,
  ) async {
    try {
      final page = await _client.listPageComments(
        pageId: scope.pageId,
        postId: scope.postId,
        offset: offset,
        limit: limit,
        options: _options(scope),
        cancelToken: cancel,
      );
      return (
        items: page.items,
        canComment: page.canComment,
        nextOffset: page.nextOffset,
      );
    } on DioException catch (error) {
      if (_accessLost(error)) {
        throw const PageCommentFailure(PageCommentFailureKind.accessLost);
      }
      rethrow;
    }
  }

  Future<CommentOutput> write(
    PageCommentScope scope,
    ({String body, String? parentId, String key}) intent,
    CancelToken cancel,
  ) async {
    try {
      return await _client.createPageComment(
        pageId: scope.pageId,
        postId: scope.postId,
        body: ReplyInput(body: intent.body, parentId: intent.parentId),
        options: _options(scope, key: intent.key),
        cancelToken: cancel,
      );
    } on DioException catch (error) {
      if (_accessLost(error)) {
        throw const PageCommentFailure(PageCommentFailureKind.accessLost);
      }
      final status = error.response?.statusCode;
      if (status == 409 || status == 422) {
        throw const PageCommentFailure(PageCommentFailureKind.rejected);
      }
      if (status == 429) {
        throw const PageCommentFailure(PageCommentFailureKind.retryable);
      }
      rethrow;
    }
  }

  static bool _accessLost(DioException error) =>
      switch (error.response?.statusCode) {
        401 || 403 || 404 => true,
        _ => false,
      };

  static Options _options(PageCommentScope scope, {String? key}) => Options(
    extra: {
      ...SessionAccessInterceptor.bindSession(scope.owner),
      explicitPrivateRequestExtra: true,
      skipConsentGateExtra: true,
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: key == null ? 0 : 16 * 1024,
        maxResponseBytes: 512 * 1024,
        deadline: _budget,
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      idempotencyKeyHeader: ?key,
    },
    followRedirects: false,
    maxRedirects: 0,
    receiveTimeout: _budget,
  );
}

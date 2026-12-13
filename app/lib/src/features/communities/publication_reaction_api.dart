import 'package:dio/dio.dart';

import '../../core/api/api_client.dart' as wire;
import '../../core/api/interceptors.dart';
import '../../core/api/private_document_request.dart';
import 'publication_reaction_strip.dart';

final class PublicationReactionApi {
  const PublicationReactionApi(this._api);

  final wire.CampusApi _api;
  static const _budget = Duration(seconds: 15);

  Future<PublicationReactionSnapshot> read(
    PublicationReactionScope scope,
    CancelToken cancel,
  ) async {
    final wire.PublicationReactionState state;
    try {
      state = switch (scope.surface) {
        PublicationReactionSurface.pagePost =>
          await _api.communityPages.readPageReactions(
            pageId: scope.pageId!,
            postId: scope.publicationId,
            options: _options(scope),
            cancelToken: cancel,
          ),
        PublicationReactionSurface.forumTopic =>
          await _api.forum.readTopicReactions(
            topicId: scope.publicationId,
            options: _options(scope),
            cancelToken: cancel,
          ),
      };
    } on DioException catch (error) {
      if (_lost(error)) {
        throw const PublicationReactionFailure(
          PublicationReactionFailureKind.accessLost,
        );
      }
      rethrow;
    }
    final counts = <String, int>{};
    for (final row in state.counts) {
      final code = row.kind.toJson();
      if (counts.containsKey(code)) {
        throw const FormatException('Duplicate publication reaction kind');
      }
      counts[code] = row.count;
    }
    return PublicationReactionSnapshot(
      scope: scope,
      counts: counts,
      ownKind: state.ownKind.toJson() as String?,
      canReact: state.canReact,
    );
  }

  Future<PublicationReactionSnapshot> set(
    PublicationReactionScope scope,
    ({String? desiredKind, String idempotencyKey}) intent,
    CancelToken cancel,
  ) async {
    final options = _options(scope, key: intent.idempotencyKey);
    final kind = intent.desiredKind;
    final input = kind == null
        ? null
        : wire.PublicationReactionInput(
            kind: wire.PublicationReactionKind.fromJson(kind),
          );
    try {
      switch ((scope.surface, input)) {
        case (PublicationReactionSurface.pagePost, null):
          await _api.communityPages.removePageReaction(
            pageId: scope.pageId!,
            postId: scope.publicationId,
            options: options,
            cancelToken: cancel,
          );
        case (
          PublicationReactionSurface.pagePost,
          final wire.PublicationReactionInput data,
        ):
          await _api.communityPages.setPageReaction(
            pageId: scope.pageId!,
            postId: scope.publicationId,
            body: data,
            options: options,
            cancelToken: cancel,
          );
        case (PublicationReactionSurface.forumTopic, null):
          await _api.forum.removeTopicReaction(
            topicId: scope.publicationId,
            options: options,
            cancelToken: cancel,
          );
        case (
          PublicationReactionSurface.forumTopic,
          final wire.PublicationReactionInput data,
        ):
          await _api.forum.setTopicReaction(
            topicId: scope.publicationId,
            body: data,
            options: options,
            cancelToken: cancel,
          );
      }
    } on DioException catch (error) {
      if (_lost(error)) {
        throw const PublicationReactionFailure(
          PublicationReactionFailureKind.accessLost,
        );
      }
      if (error.response?.statusCode == 429) {
        throw const PublicationReactionFailure(
          PublicationReactionFailureKind.retryable,
        );
      }
      if (error.response?.statusCode case 409 || 422) {
        throw const PublicationReactionFailure(
          PublicationReactionFailureKind.rejected,
        );
      }
      rethrow;
    }
    // The server already acknowledged the write. Never offer another write
    // just because the fresh, read-only projection failed.
    try {
      return await read(scope, cancel);
    } on PublicationReactionFailure catch (error) {
      if (error.kind == PublicationReactionFailureKind.accessLost) rethrow;
      throw const PublicationReactionFailure(
        PublicationReactionFailureKind.refreshFailed,
      );
    } on Object {
      throw const PublicationReactionFailure(
        PublicationReactionFailureKind.refreshFailed,
      );
    }
  }

  static bool _lost(DioException error) => switch (error.response?.statusCode) {
    401 || 403 || 404 => true,
    _ => false,
  };

  static Options _options(PublicationReactionScope scope, {String? key}) =>
      Options(
        extra: {
          ...SessionAccessInterceptor.bindSession(scope.owner),
          explicitPrivateRequestExtra: true,
          skipConsentGateExtra: true,
          privateDocumentRequestExtra: PrivateDocumentRequest(
            maxRequestBytes: key == null ? 0 : 2048,
            maxResponseBytes: 8 * 1024,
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

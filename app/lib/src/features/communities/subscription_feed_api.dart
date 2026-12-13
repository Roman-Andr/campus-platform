import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/api/api_client.dart';
import '../../core/api/interceptors.dart';
import '../../core/api/private_document_request.dart';
import 'subscription_feed_pager.dart';

/// Scope-bound authenticated projection, not a directory or a saved cache.
final class SubscriptionFeedApi {
  const SubscriptionFeedApi(this._client);

  final SubscriptionFeedClient _client;
  static const _budget = Duration(seconds: 15);

  Future<SubscriptionFeedPage> fetch(
    SubscriptionFeedScope scope,
    String? cursor,
    SubscriptionFeedCancellation cancel,
  ) async {
    try {
      final page = await _client.listSubscriptionFeed(
        size: SubscriptionFeedPager.pageLimit,
        cursor: cursor,
        options: _options(scope, 128 * 1024),
        cancelToken: _token(cancel),
      );
      return SubscriptionFeedPage(
        items: [
          for (final row in page.items)
            SubscriptionFeedItem(
              target: _target(row),
              title: row.title,
              excerpt: row.excerpt,
              createdAt: row.createdAt,
            ),
        ],
        nextCursor: page.nextPage,
      );
    } on DioException catch (error) {
      if (_accessLost(error)) throw const SubscriptionFeedAccessLost();
      rethrow;
    }
  }

  Future<SubscriptionFeedOpenDecision> authorize(
    SubscriptionFeedScope scope,
    SubscriptionFeedTarget target,
    SubscriptionFeedCancellation cancel,
  ) async {
    try {
      final current = await _client.resolveSubscriptionFeedItem(
        itemId: target.id,
        kind: switch (target.kind) {
          SubscriptionFeedKind.listing =>
            ResolveSubscriptionFeedItemKind.listing,
          SubscriptionFeedKind.pagePublication =>
            ResolveSubscriptionFeedItemKind.post,
          SubscriptionFeedKind.pagePoll => ResolveSubscriptionFeedItemKind.poll,
        },
        options: _options(scope, 8 * 1024),
        cancelToken: _token(cancel),
      );
      return _target(current) == target
          ? SubscriptionFeedOpenDecision.allowed
          : SubscriptionFeedOpenDecision.targetUnavailable;
    } on DioException catch (error) {
      if (_accessLost(error)) return SubscriptionFeedOpenDecision.accessLost;
      if (error.response?.statusCode == 404) {
        return SubscriptionFeedOpenDecision.targetUnavailable;
      }
      rethrow;
    }
  }

  static bool _accessLost(DioException error) =>
      error.response?.statusCode == 401 || error.response?.statusCode == 403;

  static CancelToken _token(SubscriptionFeedCancellation operation) {
    final token = CancelToken();
    if (operation.requested) {
      token.cancel();
    } else {
      unawaited(operation.whenRequested.then((_) => token.cancel()));
    }
    return token;
  }

  static Options _options(SubscriptionFeedScope scope, int maxBytes) => Options(
    extra: {
      ...SessionAccessInterceptor.bindSession(scope.owner),
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: 0,
        maxResponseBytes: maxBytes,
        deadline: _budget,
      ),
    },
    headers: {'Cache-Control': 'no-cache, no-store'},
    followRedirects: false,
    maxRedirects: 0,
    receiveTimeout: _budget,
  );

  static SubscriptionFeedTarget _target(TimelineItem item) => (
    kind: switch (item.kind) {
      TimelineKindKnown(:final value) => switch (value) {
        TimelineKindValue.listing => SubscriptionFeedKind.listing,
        TimelineKindValue.post => SubscriptionFeedKind.pagePublication,
        TimelineKindValue.poll => SubscriptionFeedKind.pagePoll,
      },
      _ => throw const FormatException('Unknown subscription feed card type'),
    },
    id: item.id,
    pageId: item.pageId,
  );
}

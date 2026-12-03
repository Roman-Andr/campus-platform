@Timeout(Duration(seconds: 120))
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../listings/fixtures.dart' show listingJson;
import '../profile/reputation_fixture.dart';
import 'fixtures.dart';
import 'review_helpers.dart';

Map<String, Object?> page(List<Object?> items, {String? next}) => {
  'items': items,
  'next_page': next,
};

/// The public reviews of a user and the refusals of a fake server.
class FakeReviewsBackend {
  FakeReviewsBackend({this.viewer = reviewAuthorId});

  final String viewer;
  final reviews = <Map<String, Object?>>[];
  int requests = 0;
  int pageSize = 2;
  int reputationNetworkFailures = 0;
  int? reputationStatus;
  int completed = 12;

  /// A problem the list answers instead of the reviews.
  String? problem;
  String? nextPageProblem;
  int problemStatus = 500;

  String get path => '/api/v1/users/$viewer/reviews';

  ResponseBody reply(RequestOptions options) {
    final base = realtimeReply(options);
    if (base != null) return base;
    final method = options.method;
    final path = options.path;
    if (method == 'GET' && path == '/api/v1/university/cities') {
      return jsonBody(200, citiesJson);
    }
    if (method == 'GET' && path == '/api/v1/listings/listing-1') {
      return jsonBody(200, listingJson(author: viewer));
    }
    if (method == 'GET' && path == reputationPath(viewer)) {
      if (reputationNetworkFailures > 0) {
        reputationNetworkFailures--;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      if (reputationStatus case final status?) {
        return problemBody(
          status,
          status == 403 ? 'forbidden' : 'internal_error',
        );
      }
      return jsonBody(
        200,
        reputationJson(viewer, rating: 4.67, completed: completed),
      );
    }
    if (method == 'GET' && path == this.path) {
      requests++;
      final problem = this.problem;
      if (problem != null) return problemBody(problemStatus, problem);
      final cursor = options.queryParameters['cursor'] as String?;
      if (cursor == null) {
        return jsonBody(
          200,
          page(
            reviews.take(pageSize).toList(),
            next: reviews.length > pageSize ? 'page-2' : null,
          ),
        );
      }
      if (nextPageProblem case final problem?) return problemBody(500, problem);
      return jsonBody(200, page(reviews.skip(pageSize).toList()));
    }
    throw StateError('No reply for $method $path');
  }
}

String reviewsPath([String? userId]) =>
    '/users/${userId ?? reviewAuthorId}/reviews';

void main() {
  testWidgets('shows the published reviews with their answers and pages them', (
    tester,
  ) async {
    final backend = FakeReviewsBackend()
      ..reviews.addAll([
        reviewJson(
          id: 'review-1',
          authorName: 'Petr Petrov',
          tags: ['punctual', 'friendly'],
          text: 'Everything as agreed',
          publishedAt: '2026-11-21T12:00:00Z',
          reply: reviewReplyJson(),
        ),
        reviewJson(
          id: 'review-2',
          authorName: 'Petr Petrov',
          rating: 3,
          tags: ['friendly'],
          text: 'It took longer than agreed',
          publishedAt: '2026-11-22T12:00:00Z',
        ),
        reviewJson(
          id: 'review-3',
          authorName: 'Petr Petrov',
          rating: 4,
          tags: ['punctual'],
          text: 'Second page review',
          publishedAt: '2026-11-23T12:00:00Z',
        ),
      ]);
    final (_, server) = await open(
      tester,
      backend.reply,
      reviewsPath(),
      viewer: reviewAuthorId,
    );

    expect(find.byKey(const Key('profile-review-review-1')), findsOneWidget);
    expect(find.byKey(const Key('profile-review-review-2')), findsOneWidget);
    expect(find.byKey(const Key('profile-review-review-3')), findsNothing);
    expect(find.text('Everything as agreed'), findsOneWidget);
    expect(find.text('Thanks, it was a pleasure.'), findsOneWidget);
    expect(find.text('Punctual'), findsWidgets);

    await tester.tap(find.byKey(const Key('profile-reviews-more')));
    await settle(tester);

    expect(find.byKey(const Key('profile-review-review-3')), findsOneWidget);
    final second = sentTo(server, 'GET', backend.path).last;
    expect(second.query['cursor'], 'page-2');
    expect(find.byKey(const Key('profile-reviews-more')), findsNothing);
  });

  testWidgets('keeps published reviews visible while a later page is retried', (
    tester,
  ) async {
    final backend = FakeReviewsBackend()
      ..pageSize = 1
      ..nextPageProblem = 'internal_error'
      ..reviews.addAll([
        reviewJson(id: 'first', publishedAt: '2026-11-21T12:00:00Z'),
        reviewJson(id: 'second', publishedAt: '2026-11-22T12:00:00Z'),
      ]);
    await open(tester, backend.reply, reviewsPath(), viewer: reviewAuthorId);
    final more = find.byKey(const Key('profile-reviews-more'));

    await tester.tap(more);
    await settle(tester, steps: 45);
    expect(find.byKey(const Key('profile-reviews-error')), findsOneWidget);
    expect(find.byKey(const Key('profile-review-first')), findsOneWidget);
    expect(find.byKey(const Key('profile-review-second')), findsNothing);

    backend.nextPageProblem = null;
    await tester.tap(more);
    await settle(tester);
    expect(find.byKey(const Key('profile-reviews-error')), findsNothing);
    expect(find.byKey(const Key('profile-review-second')), findsOneWidget);
  });

  testWidgets('explains an empty list of reviews', (tester) async {
    final backend = FakeReviewsBackend();
    await open(tester, backend.reply, reviewsPath(), viewer: reviewAuthorId);

    expect(find.byKey(const Key('profile-reviews-empty')), findsOneWidget);
    expect(
      find.text(
        'Published reviews about you. Hidden and unrevealed reviews '
        'are not shown here.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('offers a retry after a failed load', (tester) async {
    final backend = FakeReviewsBackend()
      ..problem = 'internal_error'
      ..reviews.add(
        reviewJson(id: 'review-1', publishedAt: '2026-11-21T12:00:00Z'),
      );
    await open(tester, backend.reply, reviewsPath(), viewer: reviewAuthorId);

    expect(
      find.text('Something went wrong on the server. Please try again later.'),
      findsOneWidget,
    );

    backend.problem = null;
    await tester.tap(find.text('Try again'));
    await settle(tester);

    expect(find.byKey(const Key('profile-review-review-1')), findsOneWidget);
  });

  testWidgets('reloads the list after a reveal published in realtime', (
    tester,
  ) async {
    final backend = FakeReviewsBackend()
      ..reviews.add(
        reviewJson(id: 'review-1', publishedAt: '2026-11-21T12:00:00Z'),
      );
    final (client, _) = await open(
      tester,
      backend.reply,
      reviewsPath(),
      viewer: reviewAuthorId,
    );
    final before = backend.requests;

    expect(find.byKey(const Key('profile-review-review-2')), findsNothing);
    backend.reviews.add(
      reviewJson(
        id: 'review-2',
        text: 'A new review',
        publishedAt: '2026-11-21T12:00:00Z',
      ),
    );
    await wakeup(tester, client, {
      'kind': 'published',
      'listing_id': 'listing-1',
      'interaction_id': 'request-1',
      'version': 2,
    }, userId: reviewAuthorId);

    expect(backend.requests, greaterThan(before));
    expect(find.byKey(const Key('profile-review-review-2')), findsOneWidget);
    expect(find.text('A new review'), findsOneWidget);
  });

  testWidgets(
    'opens public reputation from a listing and hides private reviews',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final backend = FakeReviewsBackend()
        ..pageSize = 3
        ..reviews.addAll([
          reviewJson(
            id: 'public',
            text: 'Public review',
            publishedAt: '2026-11-21T12:00:00Z',
          ),
          reviewJson(
            id: 'moderated',
            text: 'Moderated review',
            publishedAt: '2026-11-21T12:00:00Z',
            hidden: true,
          ),
          reviewJson(id: 'pending', text: 'Unrevealed review'),
        ]);
      final (_, server) = await open(
        tester,
        backend.reply,
        '/listings/listing-1',
        viewer: reviewParticipantId,
      );

      await tester.tap(find.byTooltip('Reputation and reviews'));
      await settle(tester);

      expect(find.text('Rating 4.67 out of 5'), findsOneWidget);
      expect(find.text('4 eligible ratings'), findsOneWidget);
      expect(find.text('Completed interactions: 12'), findsOneWidget);
      expect(find.text('Punctual · 4'), findsOneWidget);
      expect(find.text('Public review'), findsOneWidget);
      expect(find.text('Moderated review'), findsNothing);
      expect(find.text('Unrevealed review'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Moderated review|Unrevealed review')),
        findsNothing,
      );
      expect(sentTo(server, 'GET', reputationPath(reviewAuthorId)), isNotEmpty);

      backend.reputationStatus = 403;
      unawaited(
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show(),
      );
      await settle(tester);

      expect(
        find.text("You don't have access to this action."),
        findsOneWidget,
      );
      expect(find.text('Rating 4.67 out of 5'), findsNothing);
      expect(find.text('Punctual · 4'), findsNothing);
      semantics.dispose();
    },
  );

  testWidgets('retries a public reputation request after losing the network', (
    tester,
  ) async {
    final backend = FakeReviewsBackend()..reputationNetworkFailures = 4;
    final (_, server) = await open(
      tester,
      backend.reply,
      reviewsPath(),
      viewer: reviewParticipantId,
    );

    expect(find.textContaining("Can't reach the server"), findsOneWidget);
    expect(find.text('Rating 4.67 out of 5'), findsNothing);
    expect(sentTo(server, 'GET', reputationPath(reviewAuthorId)), hasLength(4));

    backend.completed = 19;
    await tester.tap(find.text('Try again'));
    await settle(tester);

    expect(find.text('Completed interactions: 19'), findsOneWidget);
    expect(find.text('Rating 4.67 out of 5'), findsOneWidget);
  });
}

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/features/campus_search/search_results.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const searchPath = '/api/v1/campus-search';
const firstHit = {
  'id': 'subject',
  'topic_id': 'subject',
  'title': 'Bicycle club',
  'snippet': 'Meet every Thursday',
};
const secondHit = {
  'id': 'reply',
  'topic_id': 'subject',
  'title': 'Ride planning',
  'snippet': 'Bring safety lights',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('load more keeps query and scope and appends the next page', () async {
    final server = FakeHttpAdapter()
      ..route(
        (options) => switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          searchPath =>
            options.queryParameters['cursor'] == 'next'
                ? jsonBody(200, {
                    'items': [secondHit],
                    'next_page': null,
                  })
                : jsonBody(200, {
                    'items': [firstHit],
                    'next_page': 'next',
                  }),
          _ => problemBody(404, 'not_found'),
        },
      );
    final container = ProviderContainer(
      overrides: apiOverrides(adapter: server, secure: signedInStorage),
    );
    addTearDown(container.dispose);
    await container.read(authStatusProvider.future);
    final provider = campusSearchProvider((
      scope: CampusSearchScope.forum,
      text: 'cycling',
      language: 'en',
    ));
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);
    await container.read(provider.future);
    await container.read(provider.notifier).more();
    expect(container.read(provider).requireValue.items.map((hit) => hit.id), [
      'subject',
      'reply',
    ]);
    expect(
      server.sent
          .where((request) => request.path == searchPath)
          .map((r) => r.query),
      [
        {'scope': 'forum', 'q': 'cycling'},
        {'scope': 'forum', 'q': 'cycling', 'cursor': 'next'},
      ],
    );
  });

  testWidgets('general search switches between forum, skills and reference', (
    tester,
  ) async {
    final server = FakeHttpAdapter()
      ..route((options) {
        if (options.path == '/api/v1/auth/token/refresh') {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path != searchPath) return problemBody(404, 'not_found');
        final hit = switch (options.queryParameters['scope']) {
          'forum' => firstHit,
          'skills' => {
            'id': 'teacher',
            'topic_id': null,
            'title': 'Alex Taylor',
            'snippet': 'Bicycle repair',
          },
          _ => {
            'id': 'rules',
            'topic_id': null,
            'title': 'Campus rules',
            'snippet': 'Use the bicycle lockers.',
          },
        };
        return jsonBody(200, {
          'items': [hit],
          'next_page': null,
        });
      });
    final container = ProviderContainer(
      overrides: apiOverrides(adapter: server, secure: signedInStorage),
    );
    addTearDown(container.dispose);
    await container.read(authStatusProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const CampusApp()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('feed-search')), 'cycling');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feed-filters-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Forum'));
    await tester.pumpAndSettle();
    expect(find.text('Bicycle club'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Skills'));
    await tester.pumpAndSettle();
    expect(find.text('Alex Taylor'), findsOneWidget);
    expect(find.text('Bicycle club'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Campus reference'));
    await tester.pumpAndSettle();
    expect(find.text('Campus rules'), findsOneWidget);
    expect(find.textContaining('Official source'), findsOneWidget);
    expect(
      server.sent
          .where((r) => r.path == searchPath)
          .map((r) => r.query['scope']),
      ['forum', 'skills', 'reference'],
    );
  });
}

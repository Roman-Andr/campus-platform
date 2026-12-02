import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/domain/feed.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'search keeps query on pagination and isolates cached results',
    () async {
      final cache = InMemoryListingsCache();
      final server = FakeHttpAdapter(
        feed: pageJson([listingJson()], next: 'next'),
      );
      final container = ProviderContainer(
        overrides: [
          ...apiOverrides(
            adapter: server,
            cache: cache,
            secure: signedInStorage,
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authStatusProvider.future);
      final provider = listingFeedProvider(Visibility.city);
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await container.read(provider.future);
      container.read(feedSearchProvider.notifier).search('  bikes  ');
      await container.read(provider.future);
      server.feed = null;
      server.route(
        (options) => jsonBody(
          200,
          pageJson([
            {...listingJson(id: 'second'), 'title': 'Second bike'},
          ]),
        ),
      );
      await container.read(provider.notifier).more();
      final sent = server.sent.lastWhere((r) => r.path == '/api/v1/listings');
      expect(sent.query['q'], 'bikes');
      expect(sent.query['cursor'], 'next');
      expect(container.read(provider).value!.items.length, 2);
      expect(cache.pages.keys, contains('test-session-cache/city|q=bikes'));
      expect(cache.pages.keys, contains('test-session-cache/city'));
      expect(
        searchCacheKey(Visibility.city, FeedFilters.none, 'a&b'),
        isNot(searchCacheKey(Visibility.city, FeedFilters.none, 'a')),
      );
    },
  );

  testWidgets('typing searches, loads more, shows empty and clears to feed', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final server = FakeHttpAdapter(feed: pageJson([listingJson()]));
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    server.feed = null;
    server.route((options) {
      if (options.queryParameters['q'] == 'nothing') {
        return jsonBody(200, pageJson([]));
      }
      if (options.queryParameters['q'] == 'bikes') {
        final more = options.queryParameters['cursor'] != null;
        return jsonBody(
          200,
          pageJson([
            {
              ...listingJson(id: more ? 'second' : 'bike'),
              'title': more ? 'Second bike' : 'Bike result',
            },
          ], next: more ? null : 'next'),
        );
      }
      return jsonBody(200, pageJson([listingJson()]));
    });
    await tester.enterText(find.byKey(const Key('feed-search')), 'bikes');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Bike result'), findsOneWidget);
    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Bike result'), findsOneWidget);
    expect(find.text('Second bike'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('feed-search')), 'nothing');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('No matching listings'), findsOneWidget);
    await tester.tap(find.byKey(const Key('feed-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text('A desk'), findsOneWidget);
    expect(
      server.sent.lastWhere((r) => r.path == '/api/v1/listings').query['q'],
      isNull,
    );
  });
  testWidgets('a late search response cannot replace current results', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final server = DelayedSearchAdapter();
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    final field = find.byKey(const Key('feed-search'));

    await tester.enterText(field, 'previous');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(server.started.isCompleted, isTrue);

    await tester.enterText(field, 'current');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Current result'), findsOneWidget);

    server.release.complete();
    await tester.pumpAndSettle();
    expect(find.text('Current result'), findsOneWidget);
    expect(find.text('Obsolete result'), findsNothing);
  });

  testWidgets('a failed next page keeps results and can be retried', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final server = FakeHttpAdapter();
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    server.feed = null;
    var attempts = 0;
    server.route((options) {
      if (options.queryParameters['cursor'] == null) {
        return jsonBody(200, pageJson([listingJson()], next: 'more'));
      }
      if (++attempts == 1) {
        return jsonBody(400, {'title': 'Cannot load this page', 'status': 400});
      }
      return jsonBody(
        200,
        pageJson([
          {...listingJson(id: 'lamp'), 'title': 'A lamp'},
        ]),
      );
    });
    await tester.enterText(find.byKey(const Key('feed-search')), 'furniture');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('A desk'), findsOneWidget);
    expect(find.textContaining('Could not load more.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('A desk'), findsOneWidget);
    expect(find.text('A lamp'), findsOneWidget);
    expect(attempts, 2);
  });

  testWidgets(
    'home retains the query and scroll position across shell branches',
    (tester) async {
      final server = FakeHttpAdapter(
        feed: pageJson([
          for (var index = 0; index < 18; index++)
            {...listingJson(id: 'desk-$index'), 'title': 'Desk $index'},
        ]),
      );
      await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
      final search = find.byKey(const Key('feed-search'));
      await tester.enterText(search, 'desk');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      final viewport = find
          .descendant(
            of: find.byKey(const PageStorageKey('discovery-feed')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(viewport, const Offset(0, -420));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(viewport).position.pixels;
      expect(offset, greaterThan(0));

      await tester.tap(find.byKey(const Key('shell-tasks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shell-home')));
      await tester.pumpAndSettle();

      expect(tester.state<ScrollableState>(viewport).position.pixels, offset);
      tester.state<ScrollableState>(viewport).position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'desk');
    },
  );
}

class DelayedSearchAdapter extends FakeHttpAdapter {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/api/v1/listings') {
      switch (options.queryParameters['q']) {
        case 'previous':
          started.complete();
          await release.future;
          return jsonBody(
            200,
            pageJson([
              {...listingJson(), 'title': 'Obsolete result'},
            ]),
          );
        case 'current':
          return jsonBody(
            200,
            pageJson([
              {...listingJson(), 'title': 'Current result'},
            ]),
          );
      }
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/features/listings/application/feed_filters.dart';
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

  test(
    'items search retries the same page and restores its cache offline',
    () async {
      final cache = InMemoryListingsCache();
      final filters = InMemoryFeedFiltersRepository();
      final server = FakeHttpAdapter();
      ProviderContainer start({bool online = true}) => ProviderContainer(
        overrides: apiOverrides(
          adapter: server,
          cache: cache,
          filters: filters,
          network: Stream.value(online),
          secure: signedInStorage,
        ),
      );
      final catalog = listingFeedProvider(Visibility.city, items: true);
      final general = listingFeedProvider(Visibility.city);
      List<String> ids(PageListingOutput page) => [
        for (final item in page.items) item.id,
      ];

      final online = start();
      addTearDown(online.dispose);
      await online.read(authStatusProvider.future);
      await online
          .read(feedFilterSelectionProvider().notifier)
          .apply(const FeedFilters(kind: FeedKind.loan));
      online.read(feedSearchProvider.notifier).search('bikes');
      online
          .read(discoverySearchProvider(items: true).notifier)
          .search(' bikes ');
      server.feed = null;
      var attempts = 0;
      server.route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path != '/api/v1/listings') {
          return problemBody(404, 'not_found');
        }
        final query = options.queryParameters;
        if (query['catalog'] == null) {
          return jsonBody(
            200,
            pageJson([listingJson(id: 'general-loan', kind: 'loan')]),
          );
        }
        if (query['cursor'] == null) {
          return jsonBody(
            200,
            pageJson([
              listingJson(id: 'bike-gift'),
              listingJson(id: 'bike-exchange', kind: 'exchange'),
            ], next: 'mixed-cursor'),
          );
        }
        if (++attempts == 1) return problemBody(400, 'invalid_cursor');
        return jsonBody(
          200,
          pageJson([listingJson(id: 'bike-loan', kind: 'loan')]),
        );
      });

      addTearDown(online.listen(general, (_, _) {}).close);
      addTearDown(online.listen(catalog, (_, _) {}).close);
      expect(ids(await online.read(general.future)), ['general-loan']);
      expect(ids(await online.read(catalog.future)), [
        'bike-gift',
        'bike-exchange',
      ]);
      final feed = online.read(catalog.notifier);
      await expectLater(feed.more(), throwsA(isA<DioException>()));
      expect(ids(online.read(catalog).requireValue), [
        'bike-gift',
        'bike-exchange',
      ]);
      await feed.more();
      final mixed = ['bike-gift', 'bike-exchange', 'bike-loan'];
      expect(ids(online.read(catalog).requireValue), mixed);
      final catalogRequests = server.sent.where(
        (r) => r.query['catalog'] == 'items',
      );
      expect(catalogRequests.map((r) => r.query['q']), [
        'bikes',
        'bikes',
        'bikes',
      ]);
      expect(catalogRequests.map((r) => r.query['cursor']), [
        null,
        'mixed-cursor',
        'mixed-cursor',
      ]);
      expect(catalogRequests.every((r) => r.query['kind'] == null), isTrue);
      expect(
        cache.pages.keys,
        containsAll([
          'test-session-cache/city|catalog=items|q=bikes',
          'test-session-cache/city|kind=loan|q=bikes',
        ]),
      );

      server.failConnection();
      final offline = start(online: false);
      addTearDown(offline.dispose);
      await offline.read(authStatusProvider.future);
      offline.read(feedSearchProvider.notifier).search('bikes');
      offline
          .read(discoverySearchProvider(items: true).notifier)
          .search('bikes');
      addTearDown(offline.listen(catalog, (_, _) {}).close);
      addTearDown(offline.listen(general, (_, _) {}).close);
      expect(ids(await offline.read(catalog.future)), mixed);
      expect(ids(await offline.read(general.future)), ['general-loan']);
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

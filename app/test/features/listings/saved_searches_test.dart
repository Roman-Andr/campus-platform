import 'dart:async';

import 'package:campus/src/core/api/api_client.dart' show Visibility;
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/listings/domain/feed.dart';
import 'package:campus/src/features/listings/domain/saved_search.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../notifications/fixtures.dart';
import 'fixtures.dart';

const _path = '/api/v1/saved-searches';
const _catalogFilters = {
  'area': 'city',
  'catalog': 'items',
  'kind': 'giveaway',
  'category_id': 'category-items',
  'dormitory_id': 'dorm-dubki',
  'q': 'bikes',
};

void main() {
  test('saved search uses discovery filter values and an opaque route id', () {
    const filters = FeedFilters(
      kind: FeedKind.giveaway,
      categoryId: 'category-items',
      dormitoryId: 'dorm-dubki',
    );
    const selection = (filters: filters, query: 'bikes');
    final input = savedSearchFilters(
      area: Visibility.city,
      items: true,
      selection: selection,
    );
    expect(input.toJson(), _catalogFilters);
    expect(savedFeedQuery(input), selection);
    expect(
      notificationRoute('listing.saved_search', {'saved_search_id': 'id/1'}),
      '/saved-searches/id%2F1',
    );
    expect(notificationRoute('listing.saved_search', {}), isNull);
  });

  testWidgets('save the catalog query, open it, rename and delete it', (
    tester,
  ) async {
    Map<String, Object?>? saved;
    final server = FakeHttpAdapter()
      ..route((options) {
        return switch ((options.method, options.path)) {
          ('POST', _path) => jsonBody(
            201,
            saved = {...SentRequest(options).json, 'id': 'search-1'},
          ),
          ('GET', _path) => jsonBody(200, {
            'items': [?saved],
          }),
          ('GET', '$_path/search-1') => jsonBody(200, saved),
          ('PATCH', '$_path/search-1') => jsonBody(
            200,
            saved = {...?saved, ...SentRequest(options).json},
          ),
          ('DELETE', '$_path/search-1') => jsonBody(204, saved = null),
          _ => jsonBody(200, tokensJson(1)),
        };
      });
    final filters = InMemoryFeedFiltersRepository()
      ..savedItems = const FeedFilters(
        kind: FeedKind.giveaway,
        categoryId: 'category-items',
        dormitoryId: 'dorm-dubki',
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      filters: filters,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.things));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('feed-search')), 'bikes');
    await tester.pump(const Duration(milliseconds: 310));
    await tester.tap(find.byTooltip('Saved searches'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Campus bikes');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final created = server.sent.singleWhere(
      (request) => request.path == _path && request.method == 'POST',
    );
    expect(created.json, {'name': 'Campus bikes', 'filters': _catalogFilters});
    expect(
      created.headers.keys.map((key) => key.toLowerCase()),
      contains('idempotency-key'),
    );

    await tester.tap(find.byTooltip('Saved searches'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saved searches').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Campus bikes'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/saved-searches/search-1');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('feed-search')))
          .controller
          ?.text,
      'bikes',
    );
    expect(
      server.sent
          .lastWhere((request) => request.path == '/api/v1/listings')
          .query,
      containsPair('catalog', 'items'),
    );
    router.pop();
    await tester.pumpAndSettle();

    final menu = find.descendant(
      of: find.widgetWithText(ListTile, 'Campus bikes'),
      matching: find.byTooltip('Show menu'),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Bikes');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Bikes'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Bikes'),
        matching: find.byTooltip('Show menu'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete search'));
    await tester.pumpAndSettle();
    expect(
      find.text('Save a search from the feed to find it here.'),
      findsOneWidget,
    );
  });

  testWidgets('saved search controls fit on a short narrow feed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(
          language: AppLanguage.russian,
          paletteId: PaletteId.sky,
        ),
      ),
      adapter: FakeHttpAdapter(feed: pageJson([listingJson()])),
    );
    expect(find.byTooltip('Сохранённые поиски').hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('feed-filters-open')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a summary opens the stored query in the feed', (tester) async {
    final server =
        FakeHttpAdapter(
          notifications: {
            'items': [
              {
                ...notificationJson(
                  id: 'summary',
                  sequence: 1,
                  type: 'listing.saved_search',
                  en: 'New bikes are available',
                ),
                'params': {'saved_search_id': 'search-2'},
              },
            ],
            'next_page': null,
            'unread_count': 1,
          },
        )..route((options) {
          return switch (options.path) {
            '$_path/search-2' => jsonBody(200, {
              'id': 'search-2',
              'name': 'Things I need',
              'filters': _catalogFilters,
            }),
            '/api/v1/notifications/read' => jsonBody(200, {'sequence': 1}),
            _ => jsonBody(200, tokensJson(1)),
          };
        });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push(AppRoutes.notifications));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open search'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/saved-searches/search-2');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('feed-search')))
          .controller
          ?.text,
      'bikes',
    );
    expect(
      server.sent
          .lastWhere((request) => request.path == '/api/v1/listings')
          .query,
      containsPair('dormitory_id', 'dorm-dubki'),
    );
  });
}

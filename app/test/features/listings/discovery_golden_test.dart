import 'package:campus/src/app.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';

const frame = Key('discovery-golden');

final desk = {
  ...listingJson(id: 'lamp', author: 'neighbor'),
  'title': 'Настольная лампа',
  'author_name': 'Анна Смирнова',
};
final skill = {
  ...listingJson(id: 'python', author: 'neighbor', kind: 'skill'),
  'title': 'Мастерская по Python',
  'author_name': 'Михаил Иванов',
};
final notice = {
  ...listingJson(
    id: 'notice',
    author: 'neighbor',
    kind: 'publication',
    pinnedUntil: '2099-01-01T00:00:00Z',
  ),
  'title': 'Объявление кампуса',
  'author_name': 'Дарья Волкова',
};

Future<void> mount(
  WidgetTester tester,
  FakeHttpAdapter server, {
  ThemeMode mode = ThemeMode.light,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer(
    overrides: apiOverrides(
      adapter: server,
      secure: signedInStorage,
      settings: InMemorySettingsRepository(
        AppSettings(language: AppLanguage.russian, themeMode: mode),
      ),
    ),
  );
  addTearDown(container.dispose);
  await container.read(settingsControllerProvider.future);
  await container.read(authStatusProvider.future);
  await tester.pumpWidget(
    RepaintBoundary(
      key: frame,
      child: UncontrolledProviderScope(
        container: container,
        child: const CampusApp(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> capture(String name) => expectLater(
  find.byKey(frame),
  matchesGoldenFile('goldens/discovery_$name.png'),
);

void main() {
  setUpAll(() async {
    final loader = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      loader.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  testWidgets('empty home', (tester) async {
    await mount(tester, FakeHttpAdapter());
    await capture('home_empty');
  });

  testWidgets('home with a pin and regular cards', (tester) async {
    await mount(tester, FakeHttpAdapter(feed: pageJson([notice, desk, skill])));
    await capture('home_populated');
  });

  testWidgets('search results', (tester) async {
    await mount(tester, FakeHttpAdapter(feed: pageJson([desk])));
    await tester.enterText(find.byKey(const Key('feed-search')), 'лампа');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await capture('search');
  });

  testWidgets('filters in dark mode', (tester) async {
    await mount(
      tester,
      FakeHttpAdapter(feed: pageJson([desk])),
      mode: ThemeMode.dark,
    );
    await tester.tap(find.byKey(const Key('feed-filters-open')));
    await tester.pumpAndSettle();
    await capture('filters_dark');
  });

  testWidgets('favorites including a redacted unavailable entry', (
    tester,
  ) async {
    final server = FakeHttpAdapter(feed: pageJson([desk]))
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path.endsWith('/favorites')) {
          return jsonBody(
            200,
            pageJson([
              {
                'listing_id': 'lamp',
                'created_at': '2026-11-14T00:00:00Z',
                'available': true,
                'listing': {...desk, 'favorite': true},
              },
              {
                'listing_id': 'gone',
                'created_at': '2026-11-13T00:00:00Z',
                'available': false,
              },
            ]),
          );
        }
        return jsonBody(200, pageJson([]));
      });
    await mount(tester, server);
    await tester.tap(find.byKey(const Key('home-favorites')));
    await tester.pumpAndSettle();
    expect(find.text('Настольная лампа'), findsOneWidget);
    expect(find.byKey(const Key('favorite-unavailable-gone')), findsOneWidget);
    await capture('favorites');
  });
}

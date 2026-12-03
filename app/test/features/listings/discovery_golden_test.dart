import 'dart:io';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/photos/photo_image.dart';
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
  PaletteId palette = PaletteId.lavender,
  PhotoImageFactory? photoImageFactory,
  Size size = const Size(390, 844),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer(
    overrides: apiOverrides(
      adapter: server,
      secure: signedInStorage,
      photoImageFactory: photoImageFactory,
      settings: InMemorySettingsRepository(
        AppSettings(
          language: AppLanguage.russian,
          themeMode: mode,
          paletteId: palette,
        ),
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

Future<MemoryImage> _loadDeskLamp(WidgetTester tester) async {
  // Retro desk lamp by WANGYIFAN2024, CC0 1.0.
  // https://commons.wikimedia.org/wiki/File:Retro_desk_lamp.jpg
  final photo = MemoryImage(
    File('test/features/listings/fixtures/desk_lamp.jpg').readAsBytesSync(),
  );
  await tester.pumpWidget(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(key: frame),
    ),
  );
  await tester.runAsync(
    () => precacheImage(photo, tester.element(find.byKey(frame))),
  );
  return photo;
}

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
    Rect tile(String name) =>
        tester.getRect(find.byKey(ValueKey('discovery-$name')));
    expect(tile('things').top, tile('help').top);
    expect(tile('things').right, lessThan(tile('help').left));
    expect(tile('things').bottom, tile('skill').bottom);
    expect(tile('event').top, greaterThan(tile('things').bottom));
    expect(tile('event').top, tile('purchase').top);
    await capture('home_populated');
  });

  testWidgets('H01 and H02 search share the same mixed catalog fixture', (
    tester,
  ) async {
    final photo = await _loadDeskLamp(tester);
    final items = [
      {...desk, 'preview_url': 'https://storage.test/preview/lamp'},
      {
        ...listingJson(id: 'floor-lamp', kind: 'exchange'),
        'title': 'Лампа на стойке',
        'author_name': 'Михаил Иванов',
      },
      {
        ...listingJson(id: 'reading-lamp', kind: 'loan'),
        'title': 'Лампа для чтения',
        'author_name': 'Дарья Волкова',
      },
    ];
    final server = FakeHttpAdapter(feed: null)
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path != '/api/v1/listings') {
          return problemBody(404, 'not_found');
        }
        final catalog = options.queryParameters['catalog'];
        return jsonBody(200, pageJson([if (catalog == null) skill, ...items]));
      });
    await mount(
      tester,
      server,
      photoImageFactory: (_, {required cacheKey}) => photo,
    );
    await capture('items_h01');

    await tester.tap(find.byKey(const Key('discovery-things')));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('feed-search'));
    await tester.enterText(field, 'лампа');
    await tester.pump(const Duration(milliseconds: 350));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final query = server.sent
        .lastWhere((r) => r.path == '/api/v1/listings')
        .query;
    expect(query['catalog'], 'items');
    expect(query['q'], 'лампа');
    expect(query['kind'], isNull);
    expect(find.text('Вещи'), findsOneWidget);
    expect(find.text('Мастерская по Python'), findsNothing);
    for (final item in items) {
      expect(find.text(item['title']! as String), findsOneWidget);
    }
    await capture('items_h02_search');
  });

  for (final (mode, name) in [
    (ThemeMode.light, 'home_photo'),
    (ThemeMode.dark, 'home_photo_dark'),
  ]) {
    testWidgets('$name shows the visible listing photo in the tile and feed', (
      tester,
    ) async {
      final photo = await _loadDeskLamp(tester);
      final server = FakeHttpAdapter(
        feed: pageJson([
          {
            ...listingJson(
              id: 'private',
              previewUrl: 'https://storage.test/preview/private',
              previewFileId: 'private-photo',
            ),
            'title': 'Private listing',
            'visibility': 'dormitory',
            'dormitory_id': 'other-dormitory',
          },
          notice,
          {
            ...desk,
            'preview_url': 'https://storage.test/preview/lamp',
            'preview_file_id': 'lamp-photo',
          },
          skill,
        ]),
      );
      await mount(
        tester,
        server,
        mode: mode,
        photoImageFactory: (url, {required cacheKey}) {
          expect(cacheKey, 'preview:lamp-photo');
          return photo;
        },
      );
      expect(find.text('Private listing'), findsNothing);
      expect(find.byType(CampusPhoto), findsNWidgets(2));
      final photoSize = tester.getSize(
        find.byKey(const Key('listing-thumbnail-lamp')),
      );
      final cardWidth = tester
          .getSize(find.byKey(const ValueKey('lamp')))
          .width;
      expect(photoSize.width / cardWidth, closeTo(1 / 3, .02));
      expect(photoSize.width / photoSize.height, closeTo(1.2, .06));
      expect(server.sent.where((r) => r.path.endsWith('/photos')), isEmpty);
      await capture(name);
    });
  }

  testWidgets('photo card keeps its metadata readable at 200% text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final photo = await _loadDeskLamp(tester);
    await mount(
      tester,
      FakeHttpAdapter(
        feed: pageJson([
          {...desk, 'preview_url': 'https://storage.test/preview/lamp'},
        ]),
      ),
      size: const Size(320, 640),
      photoImageFactory: (url, {required cacheKey}) => photo,
    );

    final feed = find.descendant(
      of: find.byKey(const PageStorageKey('discovery-feed')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    final row = find.byKey(const ValueKey('lamp'));
    await tester.scrollUntilVisible(row, 160, scrollable: feed);
    await tester.pumpAndSettle();
    for (final label in [
      'Отдам даром',
      'Доступно',
      'Настольная лампа',
      'Анна Смирнова',
    ]) {
      final text = find.descendant(of: row, matching: find.text(label));
      expect(text.hitTestable(), findsOneWidget);
      final paragraph = tester.widget<Text>(text);
      expect(paragraph.maxLines, isNull);
      expect(paragraph.overflow, isNull);
    }
    expect(tester.takeException(), isNull);
    await capture('home_large_text');
  });

  testWidgets('short home in the sky palette keeps its controls accessible', (
    tester,
  ) async {
    await mount(
      tester,
      FakeHttpAdapter(feed: pageJson([desk])),
      palette: PaletteId.sky,
      size: const Size(320, 480),
    );
    expect(find.byKey(const Key('feed-search')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('feed-filters-open')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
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

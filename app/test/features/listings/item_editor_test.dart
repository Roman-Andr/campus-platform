import 'dart:async';

import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/domain/food.dart';
import 'package:campus/src/features/listings/presentation/components/food_time_left.dart';
import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'photo_fixtures.dart';

const _title = Key('listing-title');
const _description = Key('listing-description');
const _exchangeTerms = Key('listing-exchange-terms');
const _category = Key('listing-category');
const _exchangePath = '/api/v1/listings/exchanges';

FakeHttpAdapter _server(ResponseBody? Function(RequestOptions) mutation) =>
    FakeHttpAdapter()..route((request) {
      if (request.path.endsWith('/token/refresh')) {
        return jsonBody(200, tokensJson(1));
      }
      return mutation(request) ?? jsonBody(200, pageJson([]));
    });

Future<void> _open(
  WidgetTester tester,
  ProviderContainer container, [
  String path = '/giveaway/new',
]) async {
  unawaited(container.read(appRouterProvider).push(path));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _fill(
  WidgetTester tester, {
  String description = 'Looking for a floor lamp',
}) async {
  await tester.enterText(find.byKey(_title), 'Desk lamp');
  await tester.enterText(find.byKey(_description), description);
}

Future<void> _chooseCategory(WidgetTester tester) async {
  await _tap(tester, find.byKey(_category));
  await _tap(tester, find.text('Items').last);
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .localesTestValue = const [
      Locale('en'),
    ];
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocalesTestValue();
  });

  test('food validity uses the configured bounds and server default', () {
    expect(validFoodLifetime('', 90), isTrue);
    expect(validFoodLifetime('1', 90), isTrue);
    expect(validFoodLifetime('90', 90), isTrue);
    for (final invalid in ['0', '-1', '91', '1.5', 'later']) {
      expect(validFoodLifetime(invalid, 90), isFalse);
    }
    final now = DateTime.utc(2026, 12, 4, 10);
    withClock(Clock.fixed(now), () {
      expect(foodDeadline('', 90), isNull);
      expect(foodDeadline('90', 90), isNull);
      expect(foodDeadline('15', 90), now.add(const Duration(minutes: 15)));
    });
  });

  test(
    'assistant food expiry keeps precision and respects category limits',
    () {
      final now = DateTime.utc(2026, 12, 13, 12);
      withClock(Clock.fixed(now), () {
        final soon = now.add(const Duration(milliseconds: 500));
        final limit = now.add(const Duration(minutes: 90));
        expect(validFoodLifetime('', 90, original: soon), isTrue);
        expect(foodDeadline('', 90, original: soon), soon);
        expect(validFoodLifetime('', 90, original: limit), isTrue);
        expect(foodDeadline('', 90, original: limit), limit);
        expect(validFoodLifetime('', 89, original: limit), isFalse);
        expect(validFoodLifetime(' ', 90, original: now), isFalse);
        expect(validFoodLifetime('15', 90, original: now), isTrue);
        expect(
          foodDeadline('15', 90, original: now),
          now.add(const Duration(minutes: 15)),
        );
      });
    },
  );

  testWidgets('food countdown reaches expiry without reloading', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 4, 10);
    await withClock(Clock(() => now), () async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FoodTimeLeft(now.add(const Duration(seconds: 30))),
        ),
      );
      expect(find.text('Food available for 1 min'), findsOneWidget);
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Food offer expired'), findsOneWidget);
    });
  });

  testWidgets('food publishing requires a valid lifetime and acknowledgment', (
    tester,
  ) async {
    const path = '/api/v1/listings/giveaways';
    final server =
        _server(
            (request) =>
                request.path == path ? jsonBody(201, listingJson()) : null,
          )
          ..categories = {
            'items': [
              {'id': 'category-items', 'code': 'items', 'name': 'Items'},
              {
                'id': 'category-food',
                'code': 'food',
                'name': 'Food',
                'food_lifetime_minutes': 90,
              },
            ],
          };
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await _open(tester, container);
    await _fill(tester);
    await _tap(tester, find.byKey(_category));
    await _tap(tester, find.text('Food').last);

    final lifetime = find.byKey(const Key('food-lifetime'));
    final warning = find.byKey(const Key('food-warning'));
    final publish = find.widgetWithText(FilledButton, 'Publish');
    await tester.ensureVisible(lifetime);
    expect(
      find.textContaining('Campus does not check food quality'),
      findsOneWidget,
    );
    await tester.enterText(lifetime, '91');
    await _tap(tester, publish);
    expect(find.text('Enter a whole number from 1 to 90.'), findsOneWidget);
    expect(server.sent.where((request) => request.path == path), isEmpty);

    await tester.ensureVisible(lifetime);
    await tester.enterText(lifetime, '45');
    await _tap(tester, publish);
    expect(
      find.text('Confirm the food-sharing warning to publish.'),
      findsOneWidget,
    );
    expect(server.sent.where((request) => request.path == path), isEmpty);

    await _tap(tester, warning);
    final expected = clock.now().toUtc().add(const Duration(minutes: 45));
    await _tap(tester, publish);
    final sent = server.sent.singleWhere((request) => request.path == path);
    expect(sent.headers[idempotencyKeyHeader], isNotEmpty);
    expect(sent.json['category_id'], 'category-food');
    final date = DateTime.parse(sent.json['food_expires_at']! as String);
    expect(
      date.difference(expected).abs(),
      lessThan(const Duration(seconds: 5)),
    );
  });

  testWidgets('format switches in place and preview publishes exchange', (
    tester,
  ) async {
    final server = _server(
      (request) => request.path == _exchangePath
          ? jsonBody(201, listingJson(kind: 'exchange'))
          : null,
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await _open(tester, container);
    await _fill(tester, description: 'In good condition');
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Lend'));
    expect(find.byKey(const Key('loan-days')), findsOneWidget);
    expect(find.byKey(_exchangeTerms), findsNothing);
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Exchange'));
    expect(find.byKey(const Key('loan-days')), findsNothing);
    final terms = find.byKey(_exchangeTerms);
    await tester.ensureVisible(terms);
    await tester.enterText(terms, 'A floor lamp');
    await _chooseCategory(tester);
    await _tap(tester, find.widgetWithText(TextButton, 'Preview'));
    expect(find.text('In good condition'), findsWidgets);
    expect(find.text('A floor lamp'), findsWidgets);
    expect(
      server.sent.where((request) => request.path == _exchangePath),
      isEmpty,
    );
    await _tap(
      tester,
      find.widgetWithText(FilledButton, 'Publish').hitTestable().last,
    );
    final sent = server.sent.singleWhere(
      (request) => request.path == _exchangePath,
    );
    expect(sent.headers[idempotencyKeyHeader], isNotEmpty);
    expect(sent.json, {
      'title': 'Desk lamp',
      'description': 'In good condition',
      'exchange_terms': 'A floor lamp',
      'visibility': 'city',
      'audience': 'students',
      'category_id': 'category-items',
      'draft': false,
    });
  });

  testWidgets('system Back keeps edits, then the dialog saves a draft', (
    tester,
  ) async {
    final server = _server(
      (request) => request.path.endsWith('/giveaways')
          ? jsonBody(201, listingJson(status: 'draft'))
          : null,
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await _open(tester, container);
    await _fill(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await _tap(tester, find.text('Keep editing'));
    expect(
      tester.widget<TextFormField>(find.byKey(_title)).controller!.text,
      'Desk lamp',
    );

    await _tap(tester, find.byType(BackButton));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save draft'),
      ),
    );
    expect(find.byKey(_title), findsNothing);
    final sent = server.sent.singleWhere(
      (request) => request.path.endsWith('/giveaways'),
    );
    expect(sent.json['draft'], isTrue);
    expect(sent.json['category_id'], isNull);
  });

  testWidgets('offline save restores fields and photos after restart', (
    tester,
  ) async {
    final store = InMemoryItemDraftStore();
    final onlinePhotos = PhotoServer();
    var online = false;
    final network = StreamController<bool>.broadcast();
    addTearDown(network.close);
    final server =
        FakeHttpAdapter(
          me: null,
          feed: null,
          notifications: null,
          documents: null,
          categories: null,
        )..route((request) {
          if (!online) {
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'Offline',
            );
          }
          return switch (request.path) {
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            mePath => jsonBody(200, {...userJson, ...filledProfileJson}),
            '/api/v1/listings/categories' => jsonBody(
              200,
              pageJson([
                {'id': 'category-items', 'code': 'items', 'name': 'Items'},
              ]),
            ),
            _exchangePath => jsonBody(
              201,
              listingJson(kind: 'exchange', status: 'draft'),
            ),
            _ => onlinePhotos.handle(request) ?? jsonBody(200, pageJson([])),
          };
        });
    final overrides = [
      itemDraftStoreProvider.overrideWithValue(store),
      photoPickerProvider.overrideWithValue(
        FakePhotoPicker(files: [photoFile('front.png'), photoFile('back.png')]),
      ),
      photoConfigProvider.overrideWithValue(testPhotoConfig),
    ];

    Future<ProviderContainer> launch() async {
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        network: network.stream,
        overrides: overrides,
      );
      network.add(false);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('shell-create')));
      await _tap(tester, find.byKey(const Key('create-/exchange/new')));
      return container;
    }

    final first = await launch();
    await _fill(tester);
    await tester.enterText(find.byKey(_exchangeTerms), 'Trade for a chair');
    await _tap(tester, find.byKey(const Key('photo-gallery')));
    await _tap(tester, find.byKey(const Key('photo-earlier-1')));
    await _tap(tester, find.text('Save on this device'));
    expect(find.byKey(_title), findsNothing);
    expect(
      server.sent.where(
        (request) =>
            request.method == 'POST' &&
            (request.path == _exchangePath || request.path.contains('/files')),
      ),
      isEmpty,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    // Retaining the store models an app restart with the same database.
    final second = await launch();
    expect(second, isNot(same(first)));
    expect(find.text('Desk lamp'), findsOneWidget);
    expect(find.text('Looking for a floor lamp'), findsOneWidget);
    expect(find.text('Trade for a chair'), findsOneWidget);
    expect(find.text('On this device'), findsNWidgets(2));
    expect(find.textContaining('Draft stored on this device'), findsOneWidget);
    final saved = await store.load('test-session-cache', 'exchange');
    expect(saved!.photos.map((photo) => photo.name), ['back.png', 'front.png']);

    online = true;
    network.add(true);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save draft'));
    expect(find.byKey(_title), findsNothing);
    expect(
      server.sent.singleWhere((r) => r.path == _exchangePath).json['draft'],
      true,
    );
    expect(
      server.sent
          .singleWhere((r) => r.path == _exchangePath)
          .json['exchange_terms'],
      'Trade for a chair',
    );
    expect(onlinePhotos.attached, [
      ['file-1', 'file-2'],
    ]);
    expect(await store.load('test-session-cache', 'exchange'), isNull);
  });

  testWidgets(
    'a lost create response is retried with the same key after restart',
    (tester) async {
      final store = InMemoryItemDraftStore();
      var sendResponse = false;
      final server = _server((request) {
        if (request.path != _exchangePath) return null;
        if (!sendResponse) {
          throw DioException.connectionError(
            requestOptions: request,
            reason: 'Response lost after commit',
          );
        }
        return jsonBody(201, listingJson(kind: 'exchange', status: 'draft'));
      });
      Future<ProviderContainer> launch() => tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [itemDraftStoreProvider.overrideWithValue(store)],
      );

      await _open(tester, await launch(), '/exchange/new');
      await _fill(tester);
      await tester.enterText(find.byKey(_exchangeTerms), 'Trade for a rug');
      await _tap(tester, find.text('Save draft'));
      expect(find.text('Desk lamp'), findsOneWidget);

      sendResponse = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, await launch(), '/exchange/new');
      await _tap(tester, find.text('Retry saving to Campus'));
      expect(find.byKey(_title), findsNothing);
      final requests = server.sent
          .where((r) => r.path == _exchangePath)
          .toList();
      expect(requests.length, greaterThanOrEqualTo(2));
      expect(
        requests.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
        hasLength(1),
      );
      expect(requests.every((r) => r.json['draft'] == true), isTrue);
      expect(requests.map((r) => r.json['exchange_terms']).toSet(), {
        'Trade for a rug',
      });
      expect(await store.load('test-session-cache', 'exchange'), isNull);
    },
  );

  testWidgets('expired create can be discarded without another server write', (
    tester,
  ) async {
    final store = InMemoryItemDraftStore();
    await store.save(
      'test-session-cache',
      'exchange',
      const ItemDraft({
        'kind': 'exchange',
        'title': 'Desk lamp',
        'trustMinimum': '',
        'trustNoShows': false,
        'attempt': {
          'fields': {
            'title': 'Desk lamp',
            'description': 'Exchange',
            'draft': true,
          },
          'key': 'expired-create',
          'startedAt': '2020-01-01T00:00:00Z',
        },
      }, []),
    );
    final server = _server((_) => null);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      overrides: [itemDraftStoreProvider.overrideWithValue(store)],
    );
    await _open(tester, container, '/exchange/new');
    expect(find.textContaining('Check My listings'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Retry saving to Campus'),
          )
          .onPressed,
      isNull,
    );
    await _tap(tester, find.widgetWithText(TextButton, 'Discard local draft'));
    await _tap(
      tester,
      find.widgetWithText(FilledButton, 'Discard local draft'),
    );
    expect(
      server.sent.where((request) => request.path == _exchangePath),
      isEmpty,
    );
    expect(await store.load('test-session-cache', 'exchange'), isNull);

    await _open(tester, container, '/exchange/new');
    expect(
      tester.widget<TextFormField>(find.byKey(_title)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('discard exits without a write or stale form state', (
    tester,
  ) async {
    final server = FakeHttpAdapter();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await _open(tester, container);
    await _fill(tester);
    await _tap(tester, find.byType(BackButton));
    await _tap(tester, find.text('Leave without saving'));
    expect(
      server.sent.where((request) => request.path.endsWith('/giveaways')),
      isEmpty,
    );
    await _open(tester, container, '/loan/new');
    expect(
      tester.widget<TextFormField>(find.byKey(_title)).controller!.text,
      isEmpty,
    );
  });

  testWidgets(
    'version conflict retains draft and does not overwrite newer version',
    (tester) async {
      final server = _server((request) {
        if (request.path.endsWith('/mine')) {
          return jsonBody(200, pageJson([listingJson(status: 'draft')]));
        }
        if (request.method == 'PATCH' && request.path.endsWith('/listing-1')) {
          return problemBody(
            409,
            'listing_version_conflict',
            extra: {'current_version': 2},
          );
        }
        return null;
      });
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
      );
      container.read(appRouterProvider).go(AppRoutes.tasks);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('activity-tab-own')));
      await _tap(tester, find.byKey(const Key('my-section-drafts')));
      await _tap(tester, find.text('Edit draft'));
      await _fill(tester);
      await _tap(tester, find.text('Save changes'));

      expect(
        find.text('The listing changed. Reopen it before editing.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextFormField>(find.byKey(_description)).controller!.text,
        'Looking for a floor lamp',
      );
      final sent = server.sent.singleWhere(
        (request) => request.method == 'PATCH',
      );
      expect(sent.json['version'], 1);
    },
  );

  testWidgets(
    'a former employee sees the restriction on a direct creation route',
    (tester) async {
      final server = FakeHttpAdapter(
        me: {
          ...userJson,
          ...filledProfileJson,
          'account_type': 'former_employee',
        },
      );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
      );
      await _open(tester, container, '/exchange/new');
      expect(
        find.text('This action is unavailable for your account.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Publish'))
            .onPressed,
        isNull,
      );
      expect(
        server.sent.where((request) => request.path == _exchangePath),
        isEmpty,
      );
    },
  );

  for (final removePhoto in [false, true]) {
    testWidgets(
      removePhoto
          ? 'retry can clear a photo order after a lost response'
          : 'retry after a photo attach failure only retries the photo order',
      (tester) async {
        final photos = PhotoServer();
        var loseResponse = true;
        final server = _server((request) {
          if (request.path.endsWith('/giveaways')) {
            return jsonBody(201, listingJson());
          }
          if (request.method == 'PUT' &&
              request.path.endsWith('/photos') &&
              loseResponse) {
            if (photos.attached.isEmpty) photos.handle(request);
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'Connection reset after attaching photo',
            );
          }
          return photos.handle(request);
        });
        final container = await tester.pumpCampusApp(
          InMemorySettingsRepository(),
          adapter: server,
          overrides: [
            photoPickerProvider.overrideWithValue(
              FakePhotoPicker(files: [photoFile('lamp.png')]),
            ),
            photoConfigProvider.overrideWithValue(testPhotoConfig),
          ],
        );
        await _open(tester, container);
        await _fill(tester);
        await _chooseCategory(tester);
        await _tap(tester, find.byKey(const Key('photo-gallery')));
        await _tap(tester, find.text('Publish'));

        expect(
          find.text('The listing was saved. Photos still need to be attached.'),
          findsOneWidget,
        );
        expect(
          tester.widget<TextFormField>(find.byKey(_title)).controller!.text,
          'Desk lamp',
        );
        loseResponse = false;
        if (removePhoto) {
          await _tap(tester, find.byKey(const Key('photo-remove-0')));
        }
        container.read(networkStatusProvider.notifier).reachable();
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Save photos'));
        expect(photos.attached, [
          ['file-1'],
          if (removePhoto) <String>[] else ['file-1'],
        ]);
        expect(find.byKey(_title), findsNothing);
        expect(
          server.sent.where((request) => request.path.endsWith('/giveaways')),
          hasLength(1),
        );
        final requests = server.sent.where(
          (request) =>
              request.method == 'PUT' && request.path.endsWith('/photos'),
        );
        expect(requests.length, greaterThanOrEqualTo(2));
        expect(
          requests.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
          hasLength(removePhoto ? 2 : 1),
        );
      },
    );
  }
}

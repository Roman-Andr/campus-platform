import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart'
    show idempotencyKeyHeader;
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/presentation/event_screen.dart';
import 'package:campus/src/features/listings/presentation/publication_screen.dart';
import 'package:campus/src/features/listings/presentation/purchase_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:clock/clock.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/golden_fonts.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'photo_fixtures.dart';

const _golden = Key('collective-editor');
const _eventPath = '/api/v1/listings/event-1';
const _purchasePath = '/api/v1/listings/purchases';
const _publicationPath = '/api/v1/listings/publications';
const _headmanRoles = [
  {'role': 'headman', 'dormitory_id': 'dorm-dubki', 'faculty_id': null},
];
final _now = DateTime.utc(2026, 12, 2, 14);

final _event = {
  ...eventListingJson(
    title: 'Campus board game night',
    capacity: 12,
    remaining: 8,
    startsAt: '2026-12-05T14:00:00Z',
    endsAt: '2026-12-05T17:00:00Z',
  ),
  'description': 'Bring a game to share.',
};

Finder _field(String key) => find.byKey(Key(key));

Future<void> _type(WidgetTester tester, String key, String text) async {
  final field = _field(key);
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _category(WidgetTester tester, String key) async {
  await _tap(tester, _field(key));
  await _tap(tester, find.text('Items').last);
}

Future<void> _open(
  WidgetTester tester,
  Widget editor, {
  FakeHttpAdapter? server,
  bool headman = false,
  AppDatabase? database,
  String? cacheNamespace,
  List<Override> overrides = const [],
  Size size = const Size(390, 844),
  String language = 'en',
  PaletteId palette = PaletteId.lavender,
  Brightness brightness = Brightness.light,
  double scale = 1,
  double keyboard = 0,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final db = database ?? createTestDatabase();
  final container = ProviderContainer(
    overrides: [
      ...apiOverrides(
        adapter: server,
        secure: {...signedInStorage, 'auth.cache_namespace': ?cacheNamespace},
        overrides: [
          itemDraftStoreProvider.overrideWithValue(DriftItemDraftStore(db)),
        ],
      ),
      appDatabaseProvider.overrideWithValue(db),
      myProfileProvider.overrideWithBuild(
        (_, _) => UserOutput.fromJson({
          ...userJson,
          ...filledProfileJson,
          if (headman) 'dormitory_affiliation': 'confirmed',
          'roles': headman ? _headmanRoles : const [],
        }),
      ),
      dormitoriesProvider('city-moscow').overrideWith(
        (_) async => [
          CityPlaceOut(
            id: 'dorm-dubki',
            code: 'dubki',
            name: language == 'ru' ? 'Общежитие «Дубки»' : 'Dubki residence',
            cityId: 'city-moscow',
            cityTimezone: 'Europe/Moscow',
          ),
        ],
      ),
      facultiesProvider('city-moscow').overrideWith((_) async => []),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await container.read(authStatusProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: CampusTheme.build(palette, brightness),
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: RepaintBoundary(key: _golden, child: child),
        ),
        home: const Scaffold(),
      ),
    ),
  );
  final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(nav.push<void>(MaterialPageRoute(builder: (_) => editor)));
  await tester.pumpAndSettle();
}

Iterable<SentRequest> _writes(FakeHttpAdapter server, String path) => server
    .sent
    .where((request) => request.path == path && request.method != 'GET');

ResponseBody _readReply(RequestOptions request) =>
    request.path.endsWith('/token/refresh')
    ? jsonBody(200, tokensJson(1))
    : jsonBody(200, pageJson([]));

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets(
    'event validation focuses the first missing field with the IME open',
    (tester) => withClock(Clock.fixed(_now), () async {
      final server = FakeHttpAdapter();
      await _open(
        tester,
        const CreateEventScreen(),
        server: server,
        size: const Size(360, 550),
        scale: 2,
        keyboard: 290,
      );

      final submit = _field('event-submit');
      await _tap(tester, submit);

      final title = find.descendant(
        of: _field('event-title'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(title).focusNode.hasFocus, isTrue);
      expect(find.text('Fill in this field.').hitTestable(), findsWidgets);
      expect(_writes(server, '/api/v1/listings/events'), isEmpty);
      expect(tester.takeException(), isNull);
    }),
  );

  for (final (kind, editor) in [
    ('event', const CreateEventScreen()),
    ('purchase', const CreatePurchaseScreen()),
  ]) {
    testWidgets(
      '$kind editor retries categories and rejects unavailable values',
      (tester) => withClock(Clock.fixed(_now), () async {
        const path = '/api/v1/listings/categories';
        const current = 'category-items';
        var attempts = 0;
        final server = FakeHttpAdapter(categories: null)
          ..route((request) {
            if (request.method != 'GET' || request.path != path) {
              return _readReply(request);
            }
            if (++attempts == 1) return problemBody(400, 'validation_failed');
            return jsonBody(200, {
              'items': [
                {'id': current, 'code': 'items', 'name': 'Items'},
              ],
            });
          });

        await _open(tester, editor, server: server);

        final category = _field('$kind-category');
        expect(category, findsNothing);
        expect(attempts, 1);
        await _tap(tester, find.text('Try again'));
        expect(attempts, 2);
        final field = tester.widget<DropdownButtonFormField<String>>(category);
        expect(field.initialValue, isNull);
        expect(field.validator?.call('removed'), 'Choose from the list.');
        expect(field.validator?.call(current), isNull);
        await _category(tester, '$kind-category');
        expect(tester.state<FormFieldState<String>>(category).value, current);
      }),
    );
  }

  testWidgets(
    'an event conflict keeps the draft until the new version is reviewed',
    (tester) => withClock(Clock.fixed(_now), () async {
      final server = FakeHttpAdapter()
        ..route((request) {
          if (request.method == 'GET' && request.path == _eventPath) {
            return jsonBody(200, {
              ..._event,
              'version': 2,
              'event_location': 'Library hall',
            });
          }
          if (request.path == '$_eventPath/event') {
            final body = SentRequest(request).json;
            return body['version'] == 1
                ? problemBody(409, 'listing_version_conflict')
                : jsonBody(200, _event);
          }
          return _readReply(request);
        });
      await _open(
        tester,
        CreateEventScreen(initial: ListingOutput.fromJson(_event)),
        server: server,
        palette: PaletteId.sky,
        brightness: Brightness.dark,
      );

      await _type(tester, 'event-location', 'My proposed hall');
      await _type(tester, 'event-capacity', '14');
      await _tap(tester, _field('event-submit'));
      expect(_writes(server, '$_eventPath/event'), hasLength(1));
      expect(find.textContaining('Your draft is still here'), findsOneWidget);
      await expectLater(
        find.byKey(_golden),
        matchesGoldenFile('goldens/event-conflict.png'),
      );

      await _tap(tester, find.text('View current version'));
      expect(find.text('Library hall'), findsOneWidget);
      await _tap(tester, find.text('Close'));
      expect(find.text('My proposed hall'), findsOneWidget);
      expect(_writes(server, '$_eventPath/event'), hasLength(1));

      await _tap(tester, find.text('View current version'));
      await _tap(tester, find.text('Continue with my draft'));
      expect(find.text('My proposed hall'), findsOneWidget);
      await _tap(tester, _field('event-submit'));

      final writes = _writes(server, '$_eventPath/event');
      expect(writes, hasLength(2));
      expect(writes.last.json['version'], 2);
      expect(writes.last.json['location'], 'My proposed hall');
      expect(writes.last.json['capacity'], 14);
      expect(
        writes.last.json.keys,
        unorderedEquals([
          'version',
          'starts_at',
          'ends_at',
          'location',
          'capacity',
        ]),
      );
    }),
  );

  testWidgets(
    'purchase preview validates volume and manual retry reuses the key',
    (tester) => withClock(Clock.fixed(_now), () async {
      var offline = true;
      final server = FakeHttpAdapter()
        ..route((request) {
          if (request.path == _purchasePath) {
            if (offline) {
              throw DioException.connectionError(
                requestOptions: request,
                reason: 'Connection dropped',
              );
            }
            return jsonBody(201, purchaseListingJson());
          }
          return _readReply(request);
        });
      await _open(
        tester,
        const CreatePurchaseScreen(),
        server: server,
        palette: PaletteId.sage,
      );
      await _category(tester, 'purchase-category');
      await _type(tester, 'purchase-title', 'Printing paper');
      await _type(
        tester,
        'purchase-description',
        'A4 paper from the campus shop.',
      );
      await _type(tester, 'purchase-unit', '1 ream');
      await _type(tester, 'purchase-price', '12,50');
      await _type(tester, 'purchase-min-units', '10');
      await _type(tester, 'purchase-max-units', '2');
      await _tap(tester, find.text('Preview'));
      expect(
        find.text('The maximum cannot be below the minimum (10).'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await _type(tester, 'purchase-max-units', '20');

      await _tap(tester, find.text('Preview'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(_writes(server, _purchasePath), isEmpty);
      await expectLater(
        find.byKey(_golden),
        matchesGoldenFile('goldens/purchase-preview.png'),
      );
      await _tap(tester, find.text('Close'));

      final submit = _field('purchase-submit');
      await tester.tap(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.textContaining('Your draft is still here'), findsOneWidget);
      final attempts = _writes(server, _purchasePath).toList();
      expect(attempts, hasLength(testApiConfig.retryDelays.length + 1));
      final key = attempts.first.headers[idempotencyKeyHeader];
      expect(key, isNotNull);
      expect(
        attempts.map((request) => request.headers[idempotencyKeyHeader]),
        everyElement(key),
      );

      offline = false;
      ProviderScope.containerOf(tester.element(submit))
          .read(networkStatusProvider.notifier)
          .reachable();
      await tester.pumpAndSettle();
      await _tap(tester, submit);
      final saved = _writes(server, _purchasePath).last;
      expect(saved.headers[idempotencyKeyHeader], key);
      expect(saved.json['price_per_unit'], '12.50');
      expect(saved.json['unit_label'], '1 ream');
      expect(saved.json['min_units'], 10);
      expect(saved.json['max_units'], 20);
      expect(
        find.text('The group purchase has been published.'),
        findsOneWidget,
      );
    }),
  );

  testWidgets(
    'the publication role is visible and server refusal keeps the text',
    (tester) => withClock(Clock.fixed(_now), () async {
      final server = FakeHttpAdapter()
        ..route(
          (request) => request.path == _publicationPath
              ? problemBody(403, 'forbidden')
              : _readReply(request),
        );
      await _open(
        tester,
        const CreatePublicationScreen(),
        server: server,
        headman: true,
      );
      expect(find.text('Dubki residence'), findsOneWidget);
      expect(
        find.textContaining('Headmen can publish and pin'),
        findsOneWidget,
      );
      await _type(tester, 'publication-title', 'Water outage');
      await _type(
        tester,
        'publication-description',
        'The water will be off tomorrow.',
      );
      await _tap(tester, _field('publication-submit'));

      final post = _writes(server, _publicationPath).single;
      expect(post.json['dormitory_id'], 'dorm-dubki');
      expect(post.json['visibility'], 'dormitory');
      expect(find.textContaining('no longer have permission'), findsOneWidget);
      expect(find.text('Water outage'), findsOneWidget);
      await expectLater(
        find.byKey(_golden),
        matchesGoldenFile('goldens/publication-refused.png'),
      );
    }),
  );

  testWidgets(
    'a direct link cannot publish without an assigned scope',
    (tester) => withClock(Clock.fixed(_now), () async {
      final server = FakeHttpAdapter();
      await _open(tester, const CreatePublicationScreen(), server: server);
      expect(find.text('You have no area to publish in.'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.descendant(
          of: _field('publication-submit'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(_writes(server, _publicationPath), isEmpty);
    }),
  );

  testWidgets(
    'a saved publication reopens only in its local session and needs current rights',
    (tester) => withClock(Clock.fixed(_now), () async {
      final db = createTestDatabase();
      final server = FakeHttpAdapter()..route(_readReply);
      await _open(
        tester,
        const CreatePublicationScreen(),
        headman: true,
        database: db,
        server: server,
      );
      await _type(tester, 'publication-title', 'Water outage');
      await _type(tester, 'publication-description', 'Bring a bottle.');
      await _tap(tester, _field('listing-local-draft-save'));
      expect(find.text('Draft saved on this device.'), findsOneWidget);
      expect(_writes(server, _publicationPath), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await _open(
        tester,
        const CreatePublicationScreen(),
        database: db,
        server: server,
      );
      expect(find.text('Water outage'), findsOneWidget);
      final submit = tester.widget<FilledButton>(
        find.descendant(
          of: _field('publication-submit'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(submit.onPressed, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await _open(
        tester,
        const CreatePublicationScreen(),
        database: db,
        cacheNamespace: 'other-session',
        server: server,
      );
      expect(find.text('Water outage'), findsNothing);
      expect(_writes(server, _publicationPath), isEmpty);
    }),
  );

  testWidgets(
    'an event draft restores an interrupted photo and publishes after retry',
    (tester) => withClock(Clock.fixed(DateTime.utc(2026, 11, 14)), () async {
      final db = createTestDatabase();
      final photos = PhotoServer(verdicts: {'file-1': null});
      final server = FakeHttpAdapter()
        ..route(
          (request) =>
              photos.handle(request) ??
              (request.path.endsWith('/events')
                  ? jsonBody(201, _event)
                  : _readReply(request)),
        );
      final overrides = [
        photoPickerProvider.overrideWithValue(
          FakePhotoPicker(files: [photoFile('cover.png')], hasCamera: false),
        ),
        photoConfigProvider.overrideWithValue(testPhotoConfig),
      ];
      await _open(
        tester,
        const EventCreateRoute(),
        database: db,
        server: server,
        overrides: overrides,
      );
      await _category(tester, 'event-category');
      await _type(tester, 'event-title', 'Campus concert');
      await _type(tester, 'event-description', 'Meet in the hall');
      await _type(tester, 'event-location', 'Hall A');
      await _type(tester, 'event-capacity', '12');
      await _tap(tester, _field('photo-gallery'));
      expect(_field('photo-retry-0'), findsOneWidget);
      await _tap(tester, _field('listing-local-draft-save'));

      await tester.pumpWidget(const SizedBox.shrink());
      await _open(
        tester,
        const EventCreateRoute(),
        database: db,
        server: server,
        overrides: overrides,
      );
      expect(find.text('Campus concert'), findsOneWidget);
      expect(find.text('On this device'), findsOneWidget);
      expect(_writes(server, '/api/v1/listings/events'), isEmpty);
      await _tap(tester, _field('event-submit'));
      final published = _writes(server, '/api/v1/listings/events').single;
      expect(published.json['photo_ids'], ['file-2']);
      expect(published.json['location'], 'Hall A');
      expect(published.json['capacity'], 12);
    }),
  );

  testWidgets(
    'event creation follows the Soft Grid at 200 percent in Russian',
    (tester) => withClock(Clock.fixed(_now), () async {
      await _open(tester, const CreateEventScreen(), language: 'ru', scale: 2);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(_golden),
        matchesGoldenFile('goldens/event-create.png'),
      );
    }),
  );
}

import 'dart:async';

import 'package:campus/src/core/api/client_update.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/foundations/tokens.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/app_shell.dart';
import 'package:campus/src/core/router/deferred_location.dart';
import 'package:campus/src/core/router/destinations.dart';
import 'package:campus/src/features/chat/application/chat_config.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/presentation/chat_screen.dart';
import 'package:campus/src/features/consents/application/consents.dart';
import 'package:campus/src/features/home/presentation/create_actions_sheet.dart';
import 'package:campus/src/features/home/presentation/home_screen.dart';
import 'package:campus/src/features/listings/presentation/interaction_timeline_screen.dart';
import 'package:campus/src/features/listings/presentation/listings_screens.dart';
import 'package:campus/src/features/listings/presentation/place_offer_screen.dart';
import 'package:campus/src/features/notifications/presentation/notifications_screen.dart';
import 'package:campus/src/features/settings/presentation/settings_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/chat/chat_fixtures.dart';
import '../../features/listings/fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../realtime/fake_centrifuge.dart';
import '../realtime/realtime_test_server.dart';

Widget fixtureApp(
  GoRouter router, {
  double scale = 1,
  Locale? locale,
  Brightness brightness = Brightness.light,
}) => MaterialApp.router(
  theme: CampusTheme.build(PaletteId.lavender, brightness),
  routerConfig: router,
  locale: locale,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
);

GoRouter fixtureRouter() => GoRouter(
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(
        content: shell,
        destination: CampusDestination.values[shell.currentIndex],
        onSelect: shell.goBranch,
      ),
      branches: [
        for (final destination in CampusDestination.values)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: destination.location,
                builder: (_, _) => _Branch(destination.name),
                routes: [
                  GoRoute(
                    path: 'detail',
                    builder: (context, state) => Scaffold(
                      appBar: AppBar(title: Text('Detail ${destination.name}')),
                      body: const Text('Nested content'),
                    ),
                  ),
                ],
              ),
            ],
          ),
      ],
    ),
  ],
);

void main() {
  test(
    'destination registry keeps compatible locations and excludes Create',
    () {
      expect(CampusDestination.values.map((d) => d.location), [
        AppRoutes.home,
        AppRoutes.tasks,
        AppRoutes.chats,
        AppRoutes.profile,
      ]);
      expect(CampusDestination.values, hasLength(4));
    },
  );
  test('deferred location keeps query once and rejects external URLs', () {
    final deferred = DeferredLocation();
    deferred.remember(Uri.parse('/chats/id?message=42'));
    expect(deferred.take(), '/chats/id?message=42');
    expect(deferred.take(), isNull);
    for (final path in [
      'https://example.com/chats/id',
      '//example.com/chats/id',
    ]) {
      deferred.remember(Uri.parse(path));
      expect(deferred.take(), isNull);
    }
  });
  testWidgets(
    'branches retain text, scroll and nested stack across width change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = fixtureRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(fixtureApp(router));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'saved query');
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      double offset() => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels;
      final savedOffset = offset();
      expect(savedOffset, greaterThan(0));
      router.go('/chats/detail');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shell-home')));
      await tester.pumpAndSettle();
      expect(find.text('saved query'), findsOneWidget);
      expect(offset(), savedOffset);
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.text('saved query'), findsOneWidget);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      expect(find.text('Detail chats'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, '/chats');
    },
  );
  for (final size in [
    const Size(320, 1000),
    const Size(900, 1000),
    const Size(1440, 1000),
  ]) {
    testWidgets('navigation fits $size at 2x text', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = fixtureRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(fixtureApp(router, scale: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shell-create')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'a landscape keyboard hides obscured navigation until dismissal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(580, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = fixtureRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        fixtureApp(router, scale: 2, locale: const Locale('ru')),
      );
      await tester.pumpAndSettle();
      final create = find.byKey(const Key('shell-create'));
      final field = find.byType(TextField);
      expect(create.hitTestable(), findsOneWidget);
      await tester.enterText(field, 'кампус');
      tester.view.viewInsets = const FakeViewPadding(bottom: 170);
      await tester.pumpAndSettle();

      expect(create, findsNothing);
      expect(find.semantics.byLabel('Создать'), findsNothing);
      expect(field.hitTestable(), findsOneWidget);
      expect(find.text('кампус'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(create.hitTestable(), findsOneWidget);
      expect(find.text('кампус'), findsOneWidget);
    },
  );
  group('compact Create label', () {
    setUpAll(() async {
      final loader = FontLoader('Manrope');
      for (final weight in [400, 500, 600, 700]) {
        loader.addFont(
          rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
        );
      }
      await loader.load();
    });

    for (final width in [320.0, 360.0, 390.0]) {
      for (final (language, label) in [('en', 'Create'), ('ru', 'Создать')]) {
        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            testWidgets(
              '$label fits at ${width.toInt()}, $brightness and ${scale}x',
              (tester) async {
                await tester.binding.setSurfaceSize(Size(width, 844));
                addTearDown(() => tester.binding.setSurfaceSize(null));
                final router = fixtureRouter();
                addTearDown(router.dispose);
                await tester.pumpWidget(
                  fixtureApp(
                    router,
                    locale: Locale(language),
                    scale: scale,
                    brightness: brightness,
                  ),
                );
                await tester.pumpAndSettle();

                final create = find.byKey(const Key('shell-create'));
                final text = find.descendant(
                  of: create,
                  matching: find.text(label),
                );
                final paragraph = tester.renderObject<RenderParagraph>(text);
                final painter = TextPainter(
                  text: paragraph.text,
                  textDirection: paragraph.textDirection,
                  textScaler: paragraph.textScaler,
                  maxLines: 1,
                )..layout(maxWidth: paragraph.size.width);
                addTearDown(painter.dispose);
                expect(painter.didExceedMaxLines, isFalse);
                expect(paragraph.textScaler.scale(11), 11 * scale);
                expect(tester.getSemantics(create).label, label);

                final row = [
                  find.byKey(const ValueKey('shell-home')),
                  find.byKey(const ValueKey('shell-tasks')),
                  create,
                  find.byKey(const ValueKey('shell-chats')),
                  find.byKey(const ValueKey('shell-profile')),
                ];
                for (final control in row) {
                  final target = tester.getSize(control);
                  expect(
                    target.width,
                    greaterThanOrEqualTo(CampusGeometry.target),
                  );
                  expect(
                    target.height,
                    greaterThanOrEqualTo(CampusGeometry.target),
                  );
                  expect(control.hitTestable(), findsOneWidget);
                }
                expect(tester.getCenter(create).dx, closeTo(width / 2, .01));
                expect(tester.takeException(), isNull);
              },
            );
          }
        }
      }
    }
  });

  testWidgets('high contrast and keyboard keep Create available at 200%', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpCampusApp(InMemorySettingsRepository());
    final create = find.byKey(const Key('shell-create'));
    final bar = find.byKey(const Key('shell-compact-bar'));
    final material = tester.widget<Material>(bar);
    final outline = (material.shape! as RoundedRectangleBorder).side;
    final scheme = Theme.of(tester.element(bar)).colorScheme;
    expect(outline.color, scheme.onSurface);
    expect(outline.width, CampusGeometry.focusWidth);
    expect(tester.getRect(bar).bottom - tester.getRect(create).bottom, 24);
    bool createHasFocus() =>
        tester.getSemantics(create).flagsCollection.isFocused.toBoolOrNull() ==
        true;
    for (var tab = 0; tab < 30 && !createHasFocus(); tab++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    final node = tester.getSemantics(create);
    expect(node.flagsCollection.isFocused.toBoolOrNull(), isTrue);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.label, 'Create');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(CreateActionsSheet), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(createHasFocus(), isTrue);
    tester.semantics.tap(find.semantics.byLabel('Create'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateActionsSheet), findsOneWidget);
  });

  testWidgets('Create opens a sheet without selecting a fifth branch', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpCampusApp(InMemorySettingsRepository());
    final tasks = find.byKey(const Key('shell-tasks'));
    final create = find.byKey(const Key('shell-create'));
    await tester.tap(tasks);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(tasks).flagsCollection.isSelected.toBoolOrNull(),
      isTrue,
    );
    expect(tester.getSemantics(create).flagsCollection.isButton, isTrue);
    expect(
      tester.getSemantics(create).flagsCollection.isSelected.toBoolOrNull(),
      isNull,
    );

    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.byType(CreateActionsSheet), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CreateActionsSheet), findsNothing);
    expect(
      tester.getSemantics(tasks).flagsCollection.isSelected.toBoolOrNull(),
      isTrue,
    );

    await tester.tap(create);
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('create-/help/new'));
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-title')), findsOneWidget);
    expect(create, findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(tasks).flagsCollection.isSelected.toBoolOrNull(),
      isTrue,
    );
  });
  testWidgets('restricted account gets an explanation and no create choices', (
    tester,
  ) async {
    final server = FakeHttpAdapter(
      me: {...userJson, ...filledProfileJson, 'account_type': 'alumni'},
    );
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.byKey(const Key('shell-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('create-/help/new')), findsNothing);
    expect(
      find.text('Creation is available to current students and employees.'),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  for (final (location, screen) in [
    ('/listings/example', ListingScreen),
    ('/listings/example/interactions/interaction', InteractionTimelineScreen),
    ('/offers/example', PlaceOfferScreen),
    ('/notifications', NotificationsScreen),
    ('/chats/example?message=42', ChatScreen),
  ]) {
    testWidgets('opens the platform cold link $location', (tester) async {
      _coldLink(tester, location);
      await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        overrides: screen == ChatScreen ? _chatOverrides() : const [],
      );

      expect(find.byType(screen), findsOneWidget);
      if (screen == ChatScreen) {
        final chat = tester.widget<ChatScreen>(find.byType(ChatScreen));
        expect(chat.id, 'example');
        expect(chat.initialSequence, 42);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(ChatScreen), findsNothing);
        expect(find.byKey(const Key('shell-chats')), findsOneWidget);
      }
    });
  }

  group('adaptive route goldens', () {
    setUpAll(() async {
      final manrope = FontLoader('Manrope');
      for (final weight in [400, 500, 600, 700]) {
        manrope.addFont(
          rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
        );
      }
      await manrope.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    for (final width in [360.0, 900.0, 1440.0]) {
      testWidgets('campus routes at ${width.toInt()}', (tester) async {
        _setViewWidth(tester, width);
        const frame = Key('adaptive-route-golden');
        final wide = width >= CampusGeometry.wideBreakpoint;
        final listing = {...listingJson(id: 'example'), 'title': 'Desk lamp'};
        final server = RealtimeTestServer(
          fallback: (options) => switch (options.path) {
            '/api/v1/listings/example' => jsonBody(200, listing),
            '/api/v1/listings/example/interactions' => jsonBody(
              200,
              pageJson([]),
            ),
            _ => problemBody(404, 'not_found'),
          },
        );
        server.adapter.feed = pageJson([listing]);
        // Device-local time keeps offset annotations independent of the runner.
        server.adapter.me = {
          ...userJson,
          ...filledProfileJson,
          'city_timezone': null,
        };
        final realtime = FakeCentrifugeClient();
        addTearDown(realtime.close);
        final container = await tester.pumpCampusApp(
          InMemorySettingsRepository(),
          adapter: server.adapter,
          overrides: [
            ..._chatOverrides(
              messageTime: DateTime(2026, 11, 14, 15, 42).toUtc(),
            ),
            realtimeClientProvider.overrideWithValue(realtime),
          ],
          repaintBoundaryKey: frame,
        );
        final router = container.read(appRouterProvider);

        for (final destination in CampusDestination.values) {
          final button = find.byKey(ValueKey('shell-${destination.name}'));
          expect(button.hitTestable(), findsOneWidget);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            destination.location,
          );
        }
        final rail = find.byType(NavigationRail);
        if (width < CampusGeometry.railBreakpoint) {
          expect(rail, findsNothing);
        } else {
          expect(tester.widget<NavigationRail>(rail).extended, wide);
        }

        expect(server.subscriptionTokenRequests, greaterThan(0));
        router.go('/chats/example?message=42');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ChatScreen>(find.byType(ChatScreen)).id,
          'example',
        );
        expect(
          tester.widget<ChatScreen>(find.byType(ChatScreen)).initialSequence,
          42,
        );
        expect(
          find.byKey(const Key('chat-tile-example')).hitTestable(),
          wide ? findsOneWidget : findsNothing,
        );
        expect(container.read(realtimeServiceProvider).isDegraded, isFalse);
        expect(find.text('15:42'), findsOneWidget);
        expect(find.textContaining('Europe/Moscow'), findsNothing);
        await expectLater(
          find.byKey(frame),
          matchesGoldenFile('goldens/chats_${width.toInt()}.png'),
        );

        router.go('/listings/example');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListingScreen>(find.byType(ListingScreen)).id,
          'example',
        );
        if (width >= CampusGeometry.railBreakpoint) {
          expect(rail.hitTestable(), findsOneWidget);
          expect(tester.widget<NavigationRail>(rail).extended, wide);
        }
        expect(find.text('Desk lamp').hitTestable(), findsWidgets);
        expect(
          find.byKey(const Key('feed-search')).hitTestable(),
          wide ? findsOneWidget : findsNothing,
        );
        expect(container.read(realtimeServiceProvider).isDegraded, isFalse);
        await expectLater(
          find.byKey(frame),
          matchesGoldenFile('goldens/listing_${width.toInt()}.png'),
        );
        if (width >= CampusGeometry.railBreakpoint) {
          for (final destination in CampusDestination.values) {
            final button = find.byKey(ValueKey('shell-${destination.name}'));
            expect(button.hitTestable(), findsOneWidget);
            await tester.tap(button);
            await tester.pumpAndSettle();
            expect(
              router.routeInformationProvider.value.uri.path,
              destination.location,
            );
            router.go('/listings/example');
            await tester.pumpAndSettle();
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('catalog retains search and scroll while a detail is open', (
    tester,
  ) async {
    _setViewWidth(tester, 1440);
    final listings = [
      for (var i = 0; i < 25; i++)
        {...listingJson(id: 'item-$i'), 'title': 'Desk lamp $i'},
    ];
    final server = FakeHttpAdapter(feed: {'items': listings, 'next_page': null})
      ..route(
        (options) => switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          '/api/v1/listings/item-4' => jsonBody(200, listings[4]),
          _ => problemBody(404, 'not_found'),
        },
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push<void>('/listings/item-4'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, AppRoutes.home);
    router.go(AppRoutes.things);
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('feed-search'));
    await tester.enterText(search, 'desk');
    await tester.pumpAndSettle(const Duration(milliseconds: 350));
    final list = find.byKey(const PageStorageKey('discovery-feed'));
    final scroll = tester.widget<ListView>(list).controller!;
    scroll.jumpTo(450);
    await tester.pumpAndSettle();
    final row = find.text('Desk lamp 4');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final offset = scroll.offset;
    expect(offset, greaterThan(0));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(ListingScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(scroll.offset, offset);
    tester.view.physicalSize = const Size(360, 820);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    expect(find.byType(ListingScreen), findsOneWidget);
    tester.view.physicalSize = const Size(1440, 820);
    await tester.pumpAndSettle();
    expect(scroll.offset, offset);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, 'desk');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ListingScreen), findsNothing);
    expect(search.hitTestable(), findsOneWidget);
  });

  testWidgets('search, create and modal dismissal work by keyboard', (
    tester,
  ) async {
    _setViewWidth(tester, 900);
    await tester.pumpCampusApp(InMemorySettingsRepository());
    final search = find.byKey(const Key('feed-search'));
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    await tester.enterText(search, 'north/south');
    await _key(tester, LogicalKeyboardKey.keyK, control: true);
    expect(tester.widget<TextField>(search).controller!.text, 'north/south');

    await _key(tester, LogicalKeyboardKey.keyN, control: true, alt: true);
    expect(find.byType(CreateActionsSheet), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(CreateActionsSheet), findsNothing);
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
  });

  testWidgets('chat draft survives resize and can be sent from the keyboard', (
    tester,
  ) async {
    _setViewWidth(tester, 1440);
    _coldLink(tester, '/chats/example?message=42');
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      overrides: _chatOverrides(),
    );
    final input = find.byKey(const Key('chat-input'));
    await tester.enterText(input, 'Draft survives');
    tester.view.physicalSize = const Size(360, 820);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, 'Draft survives');
    tester.view.physicalSize = const Size(1440, 820);
    await tester.pumpAndSettle();

    final message = find.byKey(
      const ValueKey('chat-message-01890a5d-ac96-774b-bcce-b302099a8042'),
    );
    final mouse = await tester.startGesture(
      tester.getCenter(message),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.up();
    await tester.pumpAndSettle();
    final reply = find.byKey(const ValueKey('chat-action-reply'));
    expect(reply.hitTestable(), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(reply, findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, 'Draft survives');

    await tester.tap(input);
    await _key(tester, LogicalKeyboardKey.enter, control: true);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('Draft survives'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.keyK, control: true);
    expect(
      find.byKey(const Key('chat-search-input')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('chat Back returns to the section that opened it', (
    tester,
  ) async {
    _setViewWidth(tester, 1440);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      overrides: _chatOverrides(),
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push<void>(AppRoutes.chatOf('example')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(find.byKey(const Key('feed-search')).hitTestable(), findsOneWidget);
  });

  testWidgets('listing Back returns to the conversation that opened it', (
    tester,
  ) async {
    _setViewWidth(tester, 1440);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      overrides: _chatOverrides(),
    );
    final router = container.read(appRouterProvider);
    unawaited(router.push<void>(AppRoutes.chatOf('example')));
    await tester.pumpAndSettle();
    final draft = find.byKey(const Key('chat-input'));
    await tester.enterText(draft, 'Back preserves the caller');
    unawaited(router.push<void>('/listings/example'));
    await tester.pumpAndSettle();
    expect(find.byType(ListingScreen), findsOneWidget);
    expect(find.byType(NavigationRail).hitTestable(), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(
      tester.widget<TextField>(draft).controller!.text,
      'Back preserves the caller',
    );
  });

  testWidgets('restores a cold chat anchor after sign-in', (tester) async {
    _coldLink(tester, '/chats/example?message=42');
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      secure: const {},
      overrides: _chatOverrides(),
    );
    final router = container.read(appRouterProvider);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      AppRoutes.signIn,
    );
    expect(find.byKey(const Key('shell-create')), findsNothing);

    await container
        .read(authSessionProvider)
        .setToken(
          AuthToken(
            accessToken: 'access',
            refreshToken: testRefreshToken,
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
    await tester.pumpAndSettle();
    final chat = tester.widget<ChatScreen>(find.byType(ChatScreen));
    expect(chat.id, 'example');
    expect(chat.initialSequence, 42);
  });

  testWidgets('settings overlays its caller and keeps the cold Back route', (
    tester,
  ) async {
    _coldLink(tester, AppRoutes.devices);
    await tester.pumpCampusApp(InMemorySettingsRepository());
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shell-home')), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.byKey(const Key('shell-create')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-settings')), findsOneWidget);
  });

  testWidgets('required update takes precedence over consent and sign-in', (
    tester,
  ) async {
    _coldLink(tester, '/notifications');
    final container = await tester.pumpCampusApp(InMemorySettingsRepository());
    final gate = container.read(consentGateProvider.notifier);
    unawaited(gate.require());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('consent-accept')), findsOneWidget);
    expect(find.byType(NotificationsScreen), findsNothing);

    container.read(clientUpdateRequiredProvider.notifier).require('2.0.0');
    await tester.pumpAndSettle();
    expect(find.text('Update required'), findsOneWidget);
    expect(find.byKey(const Key('consent-accept')), findsNothing);

    await container.read(authSessionProvider).clearToken();
    await tester.pumpAndSettle();
    expect(find.text('Update required'), findsOneWidget);
  });
}

List<Override> _chatOverrides({DateTime? messageTime}) => [
  appDatabaseProvider.overrideWithValue(createTestDatabase()),
  chatApiProvider.overrideWithValue(
    FakeChatApi(
      chats: [chatJson(id: 'example')],
      messages: {
        'example': [
          messageJson(chatId: 'example', sequence: 42, createdAt: messageTime),
        ],
      },
    ),
  ),
  chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
  chatConfigProvider.overrideWithValue(
    const ChatConfig(maxMessageLength: 4000, retryDelays: []),
  ),
];

void _setViewWidth(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 820);
  addTearDown(tester.view.reset);
}

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool control = false,
  bool alt = false,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(key);
  if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

void _coldLink(WidgetTester tester, String location) {
  tester.platformDispatcher.defaultRouteNameTestValue = location;
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

class _Branch extends StatefulWidget {
  const _Branch(this.name);
  final String name;
  @override
  State<_Branch> createState() => _BranchState();
}

class _BranchState extends State<_Branch> {
  final text = TextEditingController();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextField(controller: text),
        Expanded(
          child: ListView.builder(
            itemCount: 40,
            itemBuilder: (_, i) => ListTile(title: Text('${widget.name} $i')),
          ),
        ),
      ],
    ),
  );
}

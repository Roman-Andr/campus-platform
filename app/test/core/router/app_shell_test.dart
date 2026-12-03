import 'dart:async';

import 'package:campus/src/core/api/client_update.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/foundations/tokens.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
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
import 'package:campus/src/features/listings/presentation/interaction_timeline_screen.dart';
import 'package:campus/src/features/listings/presentation/listings_screens.dart';
import 'package:campus/src/features/listings/presentation/place_offer_screen.dart';
import 'package:campus/src/features/notifications/presentation/notifications_screen.dart';
import 'package:campus/src/features/settings/presentation/settings_screen.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/chat/chat_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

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
      builder: (context, state, shell) => AppShell(navigationShell: shell),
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
  for (final size in [const Size(320, 1000), const Size(1100, 1000)]) {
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
      await tester.binding.setSurfaceSize(const Size(640, 320));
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

List<Override> _chatOverrides() => [
  appDatabaseProvider.overrideWithValue(createTestDatabase()),
  chatApiProvider.overrideWithValue(
    FakeChatApi(
      chats: [chatJson(id: 'example')],
      messages: {
        'example': [messageJson(chatId: 'example', sequence: 42)],
      },
    ),
  ),
  chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
  chatConfigProvider.overrideWithValue(
    const ChatConfig(maxMessageLength: 4000, retryDelays: []),
  ),
];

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

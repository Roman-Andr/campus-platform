import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/database/offline_snapshot.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_en.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/data/chat_store.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/data/listings_repository.dart';
import 'package:campus/src/features/listings/data/my_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../chat/chat_fixtures.dart';
import 'fixtures.dart';
import 'my_listings_test.dart' show participationJson;

void main() {
  testWidgets(
    'a fresh session opens saved campus screens and blocks cancellation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final database = createTestDatabase();
      final draftStore = DriftItemDraftStore(database);
      final feed = DriftListingsCache(database);
      final my = DriftMyCache(database);
      final server =
          FakeHttpAdapter(feed: pageJson([listingJson(author: 'other')]))
            ..route((request) {
              final path = request.path;
              if (path.endsWith('/token/refresh')) {
                return jsonBody(200, tokensJson(1));
              }
              if (path.endsWith('/reservations/mine')) {
                return jsonBody(200, pageJson([participationJson()]));
              }
              if (path.endsWith('/listings/mine')) {
                return jsonBody(
                  200,
                  pageJson([
                    {...listingJson(id: 'own-listing'), 'title': 'My book'},
                  ]),
                );
              }
              if (path.endsWith('/listings/listing-1')) {
                return jsonBody(200, listingJson(author: 'other'));
              }
              if (path.endsWith('/listings/waitlist/mine')) {
                return jsonBody(200, pageJson([]));
              }
              return problemBody(404, 'not_found');
            });

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> go(String route) async {
        final context = tester.element(find.byType(Scaffold).first);
        final router = GoRouter.of(context);
        router.go(route);
        await tester.pumpAndSettle();
      }

      Future<ProviderContainer> launch({bool online = true}) =>
          tester.pumpCampusApp(
            InMemorySettingsRepository(),
            adapter: server,
            network: Stream.value(online),
            cache: feed,
            myCache: my,
            overrides: [
              appDatabaseProvider.overrideWithValue(database),
              offlineCacheDatabaseProvider.overrideWithValue(database),
              itemDraftStoreProvider.overrideWithValue(draftStore),
              chatApiProvider.overrideWithValue(FakeChatApi()),
              clearNativeSessionDataProvider.overrideWithValue(
                database.clearPrivateData,
              ),
            ],
          );

      await launch();
      expect(find.text('A desk'), findsOneWidget);
      await tap(find.text('A desk'));
      expect(find.text('Collect on campus'), findsOneWidget);
      await go(AppRoutes.tasks);
      expect(find.text('A lamp'), findsOneWidget);
      await tap(find.byKey(const Key('activity-tab-own')));
      expect(find.text('My book'), findsOneWidget);
      await go(AppRoutes.chats);
      expect(find.text('Мария Петрова'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      server.me = null;
      server.feed = null;
      server.failConnection();
      final restarted = await launch(online: false);
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.textContaining('Data saved'), findsWidgets);
      expect(find.text('A desk'), findsOneWidget);
      await tap(find.text('A desk'));
      expect(find.text('Collect on campus'), findsOneWidget);

      await go(AppRoutes.tasks);
      expect(find.text('A lamp'), findsOneWidget);
      final l = AppLocalizationsEn();
      final cancel = find.widgetWithText(FilledButton, l.reservationCancel);
      expect(tester.widget<FilledButton>(cancel).onPressed, isNull);
      await tap(cancel);
      expect(
        server.sent.where(
          (request) =>
              request.method == 'POST' &&
              request.path.contains('/interactions/'),
        ),
        isEmpty,
      );
      await tap(find.byKey(const Key('activity-tab-own')));
      expect(find.text('My book'), findsOneWidget);
      await go(AppRoutes.chats);
      expect(find.text('Мария Петрова'), findsWidgets);

      await draftStore.save(
        'test-session-cache',
        'giveaway',
        const ItemDraft({'title': 'Local'}, []),
      );
      expect(await draftStore.load('another-account', 'giveaway'), isNull);
      await restarted.read(authSessionProvider).clearToken();
      await tester.pumpAndSettle();
      expect(await database.select(database.listingFeeds).get(), isEmpty);
      expect(
        await ChatStore(database).loadDialogs('test-session-cache'),
        isEmpty,
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );
  testWidgets(
    'the draft list restores an autosaved form after restart and publishes it online',
    (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final database = createTestDatabase();
      final store = DriftItemDraftStore(database);
      final server = FakeHttpAdapter()
        ..route((request) {
          if (request.path.endsWith('/token/refresh')) {
            return jsonBody(200, tokensJson(1));
          }
          if (request.method == 'POST' && request.path.endsWith('/giveaways')) {
            return jsonBody(201, listingJson());
          }
          return jsonBody(200, pageJson([]));
        });

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> open(String route) async {
        final context = tester.element(find.byType(Scaffold).first);
        GoRouter.of(context).go(route);
        await tester.pumpAndSettle();
      }

      Future<void> launch() async {
        await tester.pumpCampusApp(
          InMemorySettingsRepository(),
          adapter: server,
          overrides: [itemDraftStoreProvider.overrideWithValue(store)],
        );
      }

      const owner = 'test-session-cache';
      final title = find.byKey(const Key('listing-title'));
      await launch();
      await open('/giveaway/new');
      await tester.enterText(title, 'Desk lamp draft');
      await tester.enterText(
        find.byKey(const Key('listing-description')),
        'In good condition',
      );
      await tester.pumpAndSettle();
      await open(AppRoutes.tasks);
      expect(
        (await store.load(owner, 'giveaway'))?.form['title'],
        'Desk lamp draft',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await launch();
      await open(AppRoutes.tasks);
      await tap(find.byKey(const Key('activity-tab-own')));
      await tap(find.byKey(const Key('my-section-drafts')));
      await tap(find.byKey(const Key('local-draft-giveaway')));
      expect(
        tester.widget<TextFormField>(title).controller?.text,
        'Desk lamp draft',
      );
      await tap(find.byKey(const Key('listing-category')));
      await tap(find.text('Items').last);
      await tap(find.widgetWithText(FilledButton, 'Publish'));

      expect(
        server.sent
            .where(
              (request) =>
                  request.method == 'POST' &&
                  request.path.endsWith('/giveaways'),
            )
            .single
            .json['title'],
        'Desk lamp draft',
      );
      expect(await store.load(owner, 'giveaway'), isNull);
    },
  );
}

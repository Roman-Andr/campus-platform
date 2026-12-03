import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/presentation/interaction_timeline_screen.dart';
import 'package:campus/src/features/listings/presentation/meeting_screen.dart';
import 'package:campus/src/features/listings/presentation/place_offer_screen.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/fixtures.dart';
import 'fixtures.dart';

void main() {
  late FakeHttpAdapter server;
  late FakeCentrifugeClient client;
  late int readSequence;
  late int readStatus;
  late ResponseBody Function() listingResponse;
  ResponseBody Function()? notificationsFailure;
  ResponseBody Function()? earlierPage;

  setUp(() {
    readSequence = 2;
    readStatus = 200;
    notificationsFailure = null;
    earlierPage = null;
    listingResponse = () => jsonBody(200, listingJson(kind: 'publication'));
    client = FakeCentrifugeClient();
    server = FakeHttpAdapter(
      notifications: notificationPage([
        notificationJson(id: 'n2', sequence: 2),
        notificationJson(
          id: 'n1',
          sequence: 1,
          read: true,
          en: 'Someone joined the queue of your listing.',
          ru: 'В вашу очередь встали.',
        ),
      ]),
    );
    server.route((options) {
      if (options.path.endsWith('/events')) {
        return jsonBody(200, pageJson([]));
      }
      if (options.path.endsWith('/cities')) {
        return jsonBody(200, {'items': <Object?>[]});
      }
      switch (options.path) {
        case '/api/v1/auth/token/refresh':
          return jsonBody(200, tokensJson(1));
        case '/api/v1/notifications/read':
          return readStatus == 200
              ? jsonBody(200, {'sequence': readSequence, 'unread_count': 0})
              : problemBody(readStatus, 'forbidden');
        case '/api/v1/realtime/subscription-token':
          return jsonBody(200, {
            'token': 'subscription-token',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 5))
                .toIso8601String(),
            'channel':
                (options.data! as Map<String, Object?>)['channel'] as String,
          });
        case '/api/v1/realtime/recover':
          return jsonBody(200, {
            'channel':
                (options.data! as Map<String, Object?>)['channel'] as String,
            'epoch': 'epoch-1',
            'offset': 0,
            'publications': <Object?>[],
          });
        case '/api/v1/listings/reservations/mine':
          return jsonBody(200, pageJson([]));
        case '/api/v1/listings/listing-1/interactions':
          return jsonBody(200, pageJson([]));
        case '/api/v1/listings/listing-1':
          return listingResponse();
        case '/api/v1/listings/listing-1/waitlist/me':
        case '/api/v1/listings/listing-1/waitlist/entries/entry-1':
          return jsonBody(
            200,
            waitlistJson(
              status: 'offered',
              expires: DateTime.now().toUtc().add(const Duration(hours: 1)),
            ),
          );
        case '/api/v1/notifications':
          if (options.queryParameters['cursor'] == 'older') {
            return earlierPage!();
          }
          final failure = notificationsFailure;
          if (failure != null) return failure();
          throw StateError('The inbox has its own answer');
        default:
          throw StateError('Unexpected ${options.method} ${options.path}');
      }
    });
  });

  Future<ProviderContainer> open(
    WidgetTester tester, {
    bool russian = false,
    String route = AppRoutes.home,
  }) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        AppSettings(
          language: russian ? AppLanguage.russian : AppLanguage.english,
        ),
      ),
      adapter: server,
      overrides: [realtimeClientProvider.overrideWithValue(client)],
    );
    if (route != AppRoutes.home) {
      container.read(appRouterProvider).go(route);
      await tester.pumpAndSettle();
    }
    return container;
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('home-notifications')));
    await tester.pumpAndSettle();
  }

  Finder tile(String id) => find.byKey(ValueKey('notification-$id'));

  int readRequests() => server.sent
      .where((request) => request.path == '/api/v1/notifications/read')
      .length;

  testWidgets(
    'the home badge counts unread notifications and opens the inbox',
    (tester) async {
      await open(tester);

      expect(find.byKey(const Key('home-notifications')), findsOneWidget);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);

      await openInbox(tester);

      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('A place is free — book it now.'), findsOneWidget);
      expect(tile('n1'), findsOneWidget);
      expect(find.text('Unread (1)'), findsOneWidget);
      expect(find.text('Read'), findsOneWidget);
      expect(
        find.descendant(of: tile('n2'), matching: find.byIcon(Icons.circle)),
        findsOneWidget,
      );
      expect(find.text('Listings'), findsWidgets);
      // 09:00 UTC in the Moscow zone of the profile.
      expect(
        find.descendant(of: tile('n2'), matching: find.textContaining('12:00')),
        findsOneWidget,
      );
    },
  );

  testWidgets('tapping a notification marks it read and opens the listing', (
    tester,
  ) async {
    await open(tester);
    await openInbox(tester);

    await tester.tap(tile('n2'));
    await tester.pumpAndSettle();

    expect(
      server.sent
          .singleWhere(
            (request) => request.path == '/api/v1/notifications/read',
          )
          .json,
      {'through_id': 'n2'},
    );
    expect(find.text('Listing'), findsOneWidget);
  });

  testWidgets(
    'the important offer action opens its offer and reads through it',
    (tester) async {
      readSequence = 4;
      server.notifications = notificationPage([
        {
          ...notificationJson(id: 'offer', sequence: 4, type: 'listing.offer'),
          'params': {'listing_id': 'listing-1', 'entry_id': 'entry-1'},
        },
        {
          ...notificationJson(
            id: 'group',
            sequence: 3,
            type: 'listing.waitlist_joined',
            en: 'Updates for this item: 3',
          ),
          'event_count': 3,
        },
        notificationJson(id: 'previous', sequence: 2, read: true),
      ]);
      await open(tester);
      await openInbox(tester);

      expect(find.text('Unread (2)'), findsOneWidget);
      expect(find.text('Updates for this item: 3'), findsOneWidget);
      expect(find.text('Grouped'), findsOneWidget);
      expect(
        find.descendant(of: tile('group'), matching: find.text('Grouped')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(tile('offer')).dy,
        lessThan(tester.getTopLeft(tile('group')).dy),
      );
      expect(
        tester.getTopLeft(tile('group')).dy,
        lessThan(tester.getTopLeft(tile('previous')).dy),
      );

      await tester.tap(find.text('View offer'));
      await tester.pumpAndSettle();

      final offer = tester.widget<PlaceOfferScreen>(
        find.byType(PlaceOfferScreen),
      );
      expect(offer.entryId, 'entry-1');
      expect(find.text('Confirm'), findsOneWidget);
      expect(
        server.sent
            .singleWhere(
              (request) => request.path == '/api/v1/notifications/read',
            )
            .json,
        {'through_id': 'offer'},
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Unread (2)'), findsNothing);
      expect(find.byIcon(Icons.circle), findsNothing);
      expect(find.text('Grouped'), findsOneWidget);
      await tester.tap(tile('group'));
      await tester.pumpAndSettle();
      expect(find.text('Listing'), findsOneWidget);
      expect(readRequests(), 1);
    },
  );

  testWidgets('a removed listing shows a clear screen without server details', (
    tester,
  ) async {
    listingResponse = () => problemBody(404, 'not_found');
    await open(tester);
    await openInbox(tester);

    await tester.tap(tile('n2'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'The listing is unavailable. It may have been removed or access has '
        'changed.',
      ),
      findsOneWidget,
    );
    expect(find.text('Server detail'), findsNothing);
  });

  testWidgets('marking all read clears the badge', (tester) async {
    await open(tester);
    await openInbox(tester);

    await tester.tap(find.byKey(const Key('notifications-mark-all-read')));
    await tester.pumpAndSettle();

    expect(
      server.sent
          .singleWhere(
            (request) => request.path == '/api/v1/notifications/read',
          )
          .json,
      {'through_id': 'n2'},
    );
    expect(find.byIcon(Icons.circle), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });

  testWidgets(
    'a failed read keeps the unread state and retries the same item',
    (tester) async {
      readStatus = 403;
      await open(tester);
      await openInbox(tester);

      final mark = find.byKey(const Key('notifications-mark-all-read'));
      await tester.tap(mark);
      await tester.pump();
      expect(tester.widget<IconButton>(mark).onPressed, isNull);
      expect(find.text('Unread (1)'), findsOneWidget);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Could not mark notifications'),
        findsOneWidget,
      );
      expect(find.text('Unread (1)'), findsOneWidget);
      expect(readRequests(), 1);

      readStatus = 200;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Unread (1)'), findsNothing);
      expect(
        server.sent
            .where((request) => request.path == '/api/v1/notifications/read')
            .map((request) => request.json),
        [
          {'through_id': 'n2'},
          {'through_id': 'n2'},
        ],
      );
    },
  );

  testWidgets('a failed next page leaves the inbox visible and can retry', (
    tester,
  ) async {
    server.notifications = null;
    notificationsFailure = () => jsonBody(
      200,
      notificationPage([
        notificationJson(id: 'n2', sequence: 2),
      ], next: 'older'),
    );
    earlierPage = () => problemBody(403, 'forbidden');
    await open(tester, route: AppRoutes.notifications);

    await tester.tap(find.text('Load earlier notifications'));
    await tester.pumpAndSettle();
    expect(tile('n2'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    earlierPage = () => jsonBody(
      200,
      notificationPage([
        notificationJson(id: 'n1', sequence: 1, read: true),
      ], unread: 1),
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(tile('n2'), findsOneWidget);
    expect(tile('n1'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('an expired offer opens the listing', (tester) async {
    server.notifications = notificationPage([
      notificationJson(
        id: 'expired',
        sequence: 2,
        type: 'listing.offer_expired',
        en: 'Your waitlist offer expired.',
      ),
    ]);
    await open(tester, route: AppRoutes.notifications);
    expect(find.text('This offer is no longer available.'), findsOneWidget);
    await tester.tap(find.text('Open listing'));
    await tester.pumpAndSettle();

    expect(find.text('Listing'), findsOneWidget);
    expect(readRequests(), 1);
  });

  testWidgets('an empty inbox explains itself', (tester) async {
    server.notifications = notificationPage([]);
    await open(tester, route: AppRoutes.notifications);

    expect(find.byKey(const Key('notifications-empty')), findsOneWidget);
    expect(find.text('No notifications yet'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const Key('notifications-mark-all-read')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('a rejected inbox shows the localized problem and a retry', (
    tester,
  ) async {
    server.notifications = null;
    notificationsFailure = () => problemBody(403, 'forbidden');
    await open(tester, route: AppRoutes.notifications);

    expect(find.text("You don't have access to this action."), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a notification without a destination opens no screen', (
    tester,
  ) async {
    server.notifications = notificationPage([
      notificationJson(id: 'n9', sequence: 9, type: 'unknown.type'),
    ]);
    await open(tester);
    await openInbox(tester);

    await tester.tap(tile('n9'));
    await tester.pumpAndSettle();

    expect(
      find.text('There is no screen for this notification in the app yet.'),
      findsOneWidget,
    );
    expect(find.text('Notifications'), findsOneWidget);
    expect(tile('n9'), findsOneWidget);
    expect(readRequests(), 0);
  });

  testWidgets('a realtime wakeup adds a notification to the open inbox', (
    tester,
  ) async {
    await open(tester);
    await openInbox(tester);

    server.notifications = notificationPage([
      notificationJson(
        id: 'n3',
        sequence: 3,
        en: 'A meeting was proposed.',
        ru: 'Вам предложили встречу.',
      ),
      notificationJson(id: 'n2', sequence: 2),
      notificationJson(id: 'n1', sequence: 1, read: true),
    ]);
    (client.getSubscription('user#${userJson['id']}')! as FakeSubscription)
        .addPublication(
          offset: 1,
          data: {'notification_id': 'n3', 'sequence': 3},
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(tile('n3'), findsOneWidget);
    expect(find.text('A meeting was proposed.'), findsOneWidget);
  });

  testWidgets('tapping an activity notification opens the history and marks it '
      'read', (tester) async {
    server.notifications = notificationPage([
      notificationJson(
        id: 'n4',
        sequence: 4,
        type: 'listing.activity',
        interactionId: 'request-1',
      ),
    ]);
    await open(tester);
    await openInbox(tester);

    await tester.tap(tile('n4'));
    await tester.pumpAndSettle();

    expect(find.byType(InteractionTimelineScreen), findsOneWidget);
    expect(readRequests(), 1);
  });

  testWidgets('tapping a meeting notification opens the meeting and marks it '
      'read', (tester) async {
    server.notifications = notificationPage([
      notificationJson(
        id: 'n5',
        sequence: 5,
        type: 'listing.meeting.proposed',
        interactionId: 'request-1',
      ),
    ]);
    await open(tester);
    await openInbox(tester);

    await tester.tap(tile('n5'));
    await tester.pumpAndSettle();

    expect(find.byType(MeetingScreen), findsOneWidget);
    expect(readRequests(), 1);
  });

  testWidgets('the inbox picks up the read cursor of another device on '
      'resume', (tester) async {
    await open(tester);
    await openInbox(tester);
    expect(find.byIcon(Icons.circle), findsOneWidget);

    // Another device read both notifications: no new record appears, only
    // the server-side read cursor moves.
    server.notifications = notificationPage([
      notificationJson(id: 'n2', sequence: 2, read: true),
      notificationJson(id: 'n1', sequence: 1, read: true),
    ]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.circle), findsNothing);
    expect(find.byKey(const Key('notifications-list')), findsOneWidget);
    expect(tile('n2'), findsOneWidget);
    expect(find.text('Unread (1)'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });

  testWidgets('Russian notification texts', (tester) async {
    server.notifications = notificationPage([
      {
        ...notificationJson(
          id: 'n2',
          sequence: 2,
          type: 'listing.waitlist_joined',
          ru: 'Обновлений по этому объекту: 5',
          en: 'Updates for this item: 5',
        ),
        'event_count': 5,
      },
    ]);
    await open(tester, russian: true);
    await openInbox(tester);

    expect(find.text('Уведомления'), findsOneWidget);
    expect(find.text('Обновлений по этому объекту: 5'), findsOneWidget);
    expect(find.text('Сводка'), findsOneWidget);
    expect(find.text('Updates for this item: 5'), findsNothing);
  });
}

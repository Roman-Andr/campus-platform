import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/api_failure_message.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_en.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_ru.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/presentation/listings_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';

void main() {
  test('new and unknown statuses have distinct RU/EN labels', () {
    final en = AppLocalizationsEn();
    final ru = AppLocalizationsRu();
    for (final entry in {
      'draft': ['Draft', 'Черновик'],
      'completed': ['Completed', 'Завершено'],
      'hidden': ['Hidden', 'Скрыто'],
      'future': ['Status unavailable', 'Статус недоступен'],
    }.entries) {
      expect(
        listingName(en, ListingStatus.fromJson(entry.key)),
        entry.value[0],
      );
      expect(
        listingName(ru, ListingStatus.fromJson(entry.key)),
        entry.value[1],
      );
    }
    expect(interactionName(en, InteractionStatus.completed), 'Completed');
    expect(interactionName(ru, InteractionStatus.completed), 'Завершено');
    expect(interactionName(en, InteractionStatus.noShow), 'No show');
    expect(interactionName(ru, InteractionStatus.noShow), 'Неявка');
    expect(
      interactionName(en, InteractionStatus.fromJson('future')),
      'Status unavailable',
    );
  });

  test('trust threshold problem has a message in both locales', () {
    final problem = Problem.fromJson({
      'type': 'urn:test',
      'title': 'Technical title',
      'status': 409,
      'code': 'trust_threshold',
    });
    expect(problem.code, ProblemCode.trustThreshold);
    final failure = ProblemFailure(problem);
    expect(
      apiFailureMessage(AppLocalizationsEn(), failure),
      'You do not meet this listing’s trust requirements.',
    );
    expect(
      apiFailureMessage(AppLocalizationsRu(), failure),
      'Вы не проходите порог доверия для этого объявления.',
    );
  });

  testWidgets('category failure prevents publishing and can be retried', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    var available = false;
    final server = FakeHttpAdapter(categories: null)
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        return available
            ? jsonBody(200, {
                'items': [
                  {'id': 'category-items', 'code': 'items', 'name': 'Items'},
                ],
              })
            : problemBody(503, 'internal_error');
      });
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.byKey(const Key('shell-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-/giveaway/new')));
    await tester.pumpAndSettle();
    expect(
      find.text('Something went wrong on the server. Please try again later.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Publish'))
          .onPressed,
      isNull,
    );
    available = true;
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('listing-category')), findsOneWidget);
  });
  testWidgets('feed opens a card and explains an already reserved item', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    var occupied = false;
    final server =
        FakeHttpAdapter(
          feed: pageJson([listingJson(author: 'other', status: 'busy')]),
        )..route((options) {
          if (options.path.endsWith('/token/refresh')) {
            return jsonBody(200, tokensJson(1));
          }
          if (options.path.endsWith('/waitlist/me')) {
            return problemBody(404, 'not_found');
          }
          if (options.path.endsWith('/reservations/mine')) {
            return jsonBody(200, pageJson([]));
          }
          if (options.method == 'POST' &&
              options.path.endsWith('/reservations')) {
            occupied = true;
            return problemBody(409, 'listing_conflict');
          }
          if (options.path.endsWith('/listing-1')) {
            return jsonBody(
              200,
              listingJson(author: 'other', status: occupied ? 'busy' : 'active')
                ..['version'] = occupied ? 2 : 1,
            );
          }
          return problemBody(404, 'not_found');
        });
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    expect(find.text('Reserved'), findsOneWidget);
    await tester.tap(find.text('A desk'));
    await tester.pumpAndSettle();
    expect(find.text('Ivan Ivanov'), findsOneWidget);
    await tester.tap(find.text('Reserve'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This item is already reserved or no longer available. Refresh the listing.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reserve'), findsNothing);
    expect(find.text('Join queue'), findsOneWidget);
    expect(find.text('My arrangement'), findsNothing);
    final request = server.sent.singleWhere(
      (r) => r.method == 'POST' && r.path.endsWith('/reservations'),
    );
    expect(request.headers['Idempotency-Key'], isNotEmpty);
  });

  testWidgets('creation validates fields and publishes selected values', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final server = FakeHttpAdapter()
      ..route(
        (options) => options.path.endsWith('/token/refresh')
            ? jsonBody(200, tokensJson(1))
            : jsonBody(201, listingJson()),
      );
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.byKey(const Key('shell-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-/giveaway/new')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(find.text('Fill in this field.'), findsNWidgets(2));
    expect(server.sent.where((r) => r.path.endsWith('/giveaways')), isEmpty);
    await tester.enterText(find.byKey(const Key('listing-title')), 'A desk');
    await tester.enterText(
      find.byKey(const Key('listing-description')),
      'Collect on campus',
    );
    await tester.ensureVisible(find.byKey(const Key('listing-category')));
    await tester.tap(find.byKey(const Key('listing-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Items').last);
    await tester.pumpAndSettle();
    final minimum = find.byKey(const Key('listing-trust-minimum'));
    await tester.ensureVisible(minimum);
    await tester.enterText(minimum, '3');
    final noShows = find.byKey(const Key('listing-trust-no-shows'));
    await tester.ensureVisible(noShows);
    await tester.tap(noShows);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    final sent = server.sent.singleWhere((r) => r.path.endsWith('/giveaways'));
    expect(sent.json, {
      'title': 'A desk',
      'description': 'Collect on campus',
      'visibility': 'city',
      'audience': 'students',
      'category_id': 'category-items',
      'draft': false,
      'trust_min_completed': 3,
      'trust_no_uncontested_no_shows': true,
    });
  });

  testWidgets('owner sees applicant trust and can still accept or reject', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    var status = 'pending';
    Map<String, Object?> interaction() => {
      'id': 'request-1',
      'listing_id': 'listing-1',
      'participant_id': 'other',
      'participant_name': 'Boris',
      'stage': null,
      'response_due_at': null,
      'executor': false,
      'status': status,
      'meeting': null,
    };
    final server = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path.endsWith('/transition')) {
          status = status == 'pending' ? 'accepted' : status;
          return jsonBody(200, interaction());
        }
        if (options.path.endsWith('/interactions')) {
          return jsonBody(
            200,
            pageJson([
              {
                ...interaction(),
                'applicant_trust': {
                  'rating': null,
                  'completed_interactions': 0,
                  'uncontested_no_shows': 1,
                  'meets_threshold': false,
                },
              },
            ]),
          );
        }
        return jsonBody(200, {
          ...listingJson(status: 'busy'),
          'trust_min_completed': 3,
          'trust_no_uncontested_no_shows': true,
        });
      });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    unawaited(container.read(appRouterProvider).push('/listings/listing-1'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('At least 3 completed interactions'),
      findsOneWidget,
    );
    expect(find.textContaining('No uncontested no-shows'), findsOneWidget);
    expect(find.text('Boris'), findsOneWidget);
    expect(find.text('Too few reviews'), findsOneWidget);
    expect(find.text('Completed interactions: 0'), findsOneWidget);
    expect(find.text('Uncontested no-shows: 1'), findsOneWidget);
    expect(find.text('Does not meet trust requirements'), findsOneWidget);
    await tester.ensureVisible(find.text('Accept'));
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Accepted'), findsOneWidget);
    expect(server.sent.lastWhere((r) => r.method == 'POST').json, {
      'status': 'accepted',
    });
    status = 'pending';
    container.invalidate(incomingProvider);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reject'));
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(server.sent.lastWhere((r) => r.method == 'POST').json, {
      'status': 'rejected',
    });
  });

  testWidgets('offline start renders cached feed and offline banner', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final cache = InMemoryListingsCache();
    final server = FakeHttpAdapter(feed: pageJson([listingJson()]));
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      cache: cache,
    );
    expect(find.text('A desk'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    server.feed = null;
    server.failConnection();
    final offlineSecure = {
      ...signedInStorage,
      'auth.refresh_token': 'refresh-1',
    };
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      secure: offlineSecure,
      cache: cache,
    );
    expect(find.text('A desk'), findsOneWidget);
    expect(find.text("You're offline"), findsOneWidget);
  });

  testWidgets('scope switching and loading more update the feed', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final scopes = <Object?>[];
    final server =
        FakeHttpAdapter(
          feed: null,
          me: {
            ...userJson,
            ...filledProfileJson,
            'faculty_affiliation': 'confirmed',
          },
        )..route((options) {
          if (options.path.endsWith('/token/refresh')) {
            return jsonBody(200, tokensJson(1));
          }
          final area = options.queryParameters['area'];
          scopes.add(area);
          final more = options.queryParameters['cursor'] != null;
          return jsonBody(
            200,
            pageJson([
              {
                ...listingJson(id: more ? 'second' : 'first'),
                'title': more
                    ? 'Second desk'
                    : area == 'faculty'
                    ? 'Faculty desk'
                    : 'City desk',
              },
            ], next: more ? null : 'next'),
          );
        });
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    expect(find.text('City desk'), findsOneWidget);
    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Second desk'), findsOneWidget);
    final filters = find.byKey(const Key('feed-filters-open'));
    await tester.ensureVisible(filters);
    await tester.tap(filters);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feed-filter-area')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Faculty').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feed-filters-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Faculty desk'), findsOneWidget);
    expect(find.text('City desk'), findsNothing);
    expect(scopes, contains('faculty'));
  });

  testWidgets('My shows own listings and reservation statuses', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    final server = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/token/refresh')) {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path.endsWith('/reservations/mine')) {
          return jsonBody(
            200,
            pageJson([
              {
                'id': 'request',
                'listing_id': 'listing-1',
                'participant_id': userJson['id'],
                'participant_name': 'Ivan',
                'stage': null,
                'response_due_at': null,
                'executor': false,
                'status': 'accepted',
                'created_at': '2026-11-14T00:00:00Z',
                'listing': {
                  'id': 'listing-1',
                  'kind': 'giveaway',
                  'title': 'A desk',
                  'status': 'busy',
                  'city_timezone': 'Europe/Moscow',
                },
                'meeting': null,
              },
            ]),
          );
        }
        if (options.path.endsWith('/mine')) {
          return jsonBody(200, pageJson([listingJson()]));
        }
        return jsonBody(200, listingJson());
      });
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.byKey(const Key('shell-tasks')));
    await tester.pumpAndSettle();
    expect(find.text('A desk'), findsOneWidget);
    await tester.tap(find.text('My participation'));
    await tester.pumpAndSettle();
    expect(find.text('Giveaway'), findsOneWidget);
    expect(find.text('Accepted'), findsOneWidget);
    expect(find.text('A desk'), findsOneWidget);
  });
}

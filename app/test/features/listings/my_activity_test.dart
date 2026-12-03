import 'dart:async';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/core/time/city_time.dart';
import 'package:campus/src/features/listings/presentation/interaction_timeline_screen.dart';
import 'package:campus/src/features/listings/presentation/view_data/task_priority.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'interaction_timeline_test.dart' show eventJson;
import 'lesson_fixtures.dart';
import 'meeting_widget_test.dart' show meetingJson;
import 'my_listings_test.dart' show participationJson;
import 'skills_widget_test.dart' show skillServer;
import 'waitlist_test.dart' show entry;

final _now = DateTime.utc(2026, 11, 14, 12);
final _offerExpiry = _now.add(const Duration(minutes: 12));
const _offerListing = 'listing-offer';
const _campusZone = 'Europe/Moscow';

String _goldenVariant(String screen) {
  // When the device and campus offsets differ, the city-time formatter adds
  // the campus zone. Both compositions have baselines, independent of host TZ.
  final instant = switch (screen) {
    'activity' => _offerExpiry,
    'timeline' => DateTime.utc(2026, 11, 14, 9),
    _ => null,
  };
  if (instant == null) return '';
  final campus = tz.TZDateTime.from(instant, cityLocation(_campusZone));
  return campus.timeZoneOffset == instant.toLocal().timeZoneOffset
      ? ''
      : '_with_zone';
}

Map<String, Object?> _participation(
  String id,
  String title, {
  String status = 'pending',
  Map<String, Object?>? meeting,
  DateTime? returnDueAt,
  DateTime? reservationDueAt,
  DateTime? responseDueAt,
}) {
  final fixture = participationJson(status: status);
  return {
    ...fixture,
    'id': id,
    'meeting': meeting,
    'return_due_at': returnDueAt?.toIso8601String(),
    'reservation_due_at': reservationDueAt?.toIso8601String(),
    'response_due_at': responseDueAt?.toIso8601String(),
    'listing': {
      ...(fixture['listing']! as Map<String, Object?>),
      'title': title,
    },
  };
}

FakeHttpAdapter _server({bool queueFails = false}) =>
    FakeHttpAdapter()..route((request) {
      final path = request.path;
      if (path.endsWith('/token/refresh')) return jsonBody(200, tokensJson(1));
      if (path.endsWith('/reservations/mine')) {
        return jsonBody(
          200,
          pageJson([
            _participation('pending-1', 'Проектор'),
            _participation('request-1', 'Настольная лампа', status: 'accepted'),
            _participation('old-1', 'Книги', status: 'completed'),
          ]),
        );
      }
      if (path.endsWith('/waitlist/mine')) {
        if (queueFails) return problemBody(500, 'internal');
        return jsonBody(
          200,
          pageJson([
            waitlistJson(
              id: 'entry-old',
              listingId: _offerListing,
              status: 'expired',
            ),
            waitlistJson(
              id: 'entry-offer',
              listingId: _offerListing,
              status: 'offered',
              expires: _offerExpiry,
            ),
          ]),
        );
      }
      if (path.endsWith('/waitlist/entries/entry-old')) {
        return jsonBody(
          200,
          waitlistJson(
            id: 'entry-old',
            listingId: _offerListing,
            status: 'expired',
          ),
        );
      }
      if (path.endsWith('/waitlist/me') ||
          path.endsWith('/waitlist/entries/entry-offer')) {
        return jsonBody(
          200,
          waitlistJson(
            id: 'entry-offer',
            listingId: _offerListing,
            status: 'offered',
            expires: _offerExpiry,
          ),
        );
      }
      if (path.endsWith('/listings/mine')) {
        return jsonBody(200, pageJson([listingJson(status: 'draft')]));
      }
      if (path.endsWith('/events')) {
        return jsonBody(
          200,
          pageJson([
            eventJson(
              'e1',
              actor: userJson['id']! as String,
              action: 'requested',
              previous: null,
              status: 'pending',
            ),
            eventJson('e2', actor: 'other', createdAt: '2026-11-14T09:30:00Z'),
          ]),
        );
      }
      if (path == '/api/v1/listings/listing-1') {
        return jsonBody(200, {
          ...listingJson(author: 'other', status: 'busy'),
          'title': 'Настольная лампа',
        });
      }
      if (path == '/api/v1/listings/$_offerListing') {
        return jsonBody(200, {
          ...listingJson(author: 'other'),
          'id': _offerListing,
          'title': 'Настолки в кампусе',
        });
      }
      return jsonBody(200, pageJson([]));
    });

void main() {
  test('priority uses current offers, effective deadlines and stable ties', () {
    final now = _now;
    final later = now.add(const Duration(hours: 2));
    final sooner = now.add(const Duration(minutes: 30));
    final rows = [
      _participation('pending', 'Pending'),
      _participation('unknown', 'Unknown', status: 'future_status'),
      _participation('done', 'Done', status: 'completed', returnDueAt: sooner),
      _participation(
        'return',
        'Return',
        status: 'accepted',
        returnDueAt: later,
      ),
      _participation(
        'proposed',
        'Proposal',
        status: 'accepted',
        meeting: meetingJson(proposedAt: sooner.toIso8601String()),
      ),
      _participation(
        'meeting',
        'Meeting',
        status: 'accepted',
        meeting: meetingJson(scheduledAt: sooner.toIso8601String()),
        reservationDueAt: sooner,
      ),
      _participation('response', 'Response', responseDueAt: later),
    ].map(ParticipationOutput.fromJson).toList();
    final ordered = orderedParticipation(rows, now, archived: false);
    expect(ordered.map((row) => row.item.id), [
      'meeting',
      'return',
      'response',
      'pending',
      'unknown',
      'proposed',
    ]);
    expect(ordered.take(3).map((row) => row.deadline?.kind), [
      TaskDeadlineKind.meeting,
      TaskDeadlineKind.returnLoan,
      TaskDeadlineKind.response,
    ]);
    expect(rows.where(isArchivedParticipation).single.id, 'done');
    expect(taskDeadline(rows[5], sooner), isNull);

    final fresh = entry(status: 'offered', expires: sooner);
    final offers = [
      entry(position: 1),
      entry(status: 'offered', expires: now),
      entry(status: 'offered', expires: later),
      fresh,
    ];
    expect(nextPlaceOffer(offers, now), same(fresh));
    expect(nextPlaceOffer(offers, later), isNull);
  });

  testWidgets(
    'queue failure keeps participation and filters survive navigation',
    (tester) async {
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(
          const AppSettings(language: AppLanguage.russian),
        ),
        adapter: _server(queueFails: true),
      );
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.tasks);
      await tester.pumpAndSettle();
      expect(find.text('Не удалось загрузить очередь.'), findsOneWidget);
      expect(find.text('Настольная лампа'), findsOneWidget);
      await tester.tap(find.byKey(const Key('participation-archive')));
      await tester.pumpAndSettle();
      expect(find.text('Настольная лампа'), findsNothing);
      expect(find.text('Книги'), findsOneWidget);
      await tester.tap(find.byKey(const Key('activity-tab-own')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('my-section-drafts')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shell-home')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shell-tasks')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('my-section-drafts')))
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('activity-tab-participation')));
      await tester.pumpAndSettle();
      expect(find.text('Книги'), findsOneWidget);
      await tester.tap(find.byKey(const Key('participation-active')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Настольная лампа'));
      await tester.pumpAndSettle();
      final timeline = tester.widget<InteractionTimelineScreen>(
        find.byType(InteractionTimelineScreen),
      );
      expect(timeline.listingId, 'listing-1');
      expect(timeline.interactionId, 'request-1');
      router.pop();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('participation-active')))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets('My tasks renders cached participation when the server is down', (
    tester,
  ) async {
    final cache = InMemoryMyCache()
      ..pages['test-session-cache/participation'] = pageJson([
        _participation('cached', 'Saved task'),
      ])
      ..pages['test-session-cache/waitlist'] = pageJson([]);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: FakeHttpAdapter()..failConnection(),
      myCache: cache,
    );
    container.read(appRouterProvider).go(AppRoutes.tasks);
    await tester.pumpAndSettle();
    expect(find.text('Saved task'), findsOneWidget);
    expect(find.byKey(const Key('my-offline')), findsOneWidget);
  });

  testWidgets('an old offer link shows its expired entry', (tester) async {
    await withClock(Clock.fixed(_now), () async {
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(
          const AppSettings(language: AppLanguage.english),
        ),
        adapter: _server(),
      );
      final router = container.read(appRouterProvider);
      final location = notificationRoute('listing.offer', {
        'listing_id': _offerListing,
        'entry_id': 'entry-old',
      })!;
      expect(Uri.parse(location).queryParameters['entry'], 'entry-old');
      unawaited(router.push<void>(location));
      await tester.pumpAndSettle();
      expect(find.text('The offer has expired.'), findsOneWidget);
      expect(find.byKey(const Key('offer-accept-listing-offer')), findsNothing);
      router.pop();
      router.go(AppRoutes.tasks);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('activity-featured-offer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('activity-tab-queue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('queue-archive')));
      await tester.pumpAndSettle();
      expect(find.text('The offer has expired.'), findsOneWidget);
      expect(find.byKey(const Key('offer-accept-listing-offer')), findsNothing);
    });
  });

  testWidgets('a meeting notification opens a pending lesson counterproposal', (
    tester,
  ) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: skillServer(
        participations: [
          lessonParticipationJson(
            options: [lessonOptionJson(proposedBy: 'other')],
          ),
        ],
      ),
    );
    final router = container.read(appRouterProvider);
    final route = notificationRoute('listing.meeting.proposed', {
      'listing_id': 'listing-1',
      'interaction_id': 'request-1',
    })!;
    unawaited(router.push<void>(route));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lesson-options-request-1')), findsOneWidget);
    expect(find.byKey(const Key('lesson-accept-option-1')), findsOneWidget);
    expect(find.byKey(const Key('meeting-state')), findsNothing);
  });

  group('Soft Grid goldens', () {
    setUpAll(() async {
      final loader = FontLoader('Manrope');
      for (final weight in [400, 500, 600, 700]) {
        loader.addFont(
          rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
        );
      }
      await loader.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    for (final screen in ['activity', 'timeline', 'offer']) {
      testWidgets(screen, (tester) async {
        await withClock(Clock.fixed(_now), () async {
          final dark = screen == 'offer';
          await tester.binding.setSurfaceSize(Size(dark ? 360 : 390, 844));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          if (dark) {
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
          }
          final container = ProviderContainer(
            overrides: apiOverrides(
              adapter: _server(),
              secure: signedInStorage,
              settings: InMemorySettingsRepository(
                AppSettings(
                  language: dark ? AppLanguage.english : AppLanguage.russian,
                  themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                  paletteId: dark ? PaletteId.sky : PaletteId.lavender,
                ),
              ),
            ),
          );
          addTearDown(container.dispose);
          await container.read(settingsControllerProvider.future);
          await container.read(authStatusProvider.future);
          const golden = Key('activity-golden');
          await tester.pumpWidget(
            RepaintBoundary(
              key: golden,
              child: UncontrolledProviderScope(
                container: container,
                child: const CampusApp(),
              ),
            ),
          );
          final router = container.read(appRouterProvider);
          await tester.pumpAndSettle();
          router.go(AppRoutes.tasks);
          await tester.pumpAndSettle();
          if (screen == 'timeline') {
            await tester.tap(find.text('Настольная лампа'));
            await tester.pumpAndSettle();
          } else if (screen == 'offer') {
            unawaited(router.push<void>(AppRoutes.placeOfferOf(_offerListing)));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          final variant = _goldenVariant(screen);
          await expectLater(
            find.byKey(golden),
            matchesGoldenFile('goldens/my_activity_$screen$variant.png'),
          );
          await tester.pumpWidget(const SizedBox.shrink());
        });
      });
    }
  });
}

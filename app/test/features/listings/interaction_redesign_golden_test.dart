import 'dart:async';

import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/patterns/patterns.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/presentation/event_no_show_screen.dart';
import 'package:campus/src/features/listings/presentation/meeting_screen.dart';
import 'package:campus/src/features/listings/presentation/no_meeting_screen.dart';
import 'package:campus/src/features/listings/presentation/no_show_screen.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'lesson_fixtures.dart';
import 'meeting_widget_test.dart' as meeting;
import 'no_meeting_widget_test.dart' as completion;
import 'no_show_widget_test.dart' as no_show;
import 'skills_widget_test.dart' as lesson;

final _date = DateTime.utc(2026, 11, 16, 12);
const _listing = 'listing-1';
const _interaction = 'request-1';

void main() {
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

  testWidgets('meeting proposal and cancellation', (tester) async {
    await withClock(Clock.fixed(_date), () async {
      final adapter = meeting.meetingServer(
        participation: () => meeting.participationJson(
          meeting: meeting.meetingJson(
            scheduledAt: '2026-11-18T14:00:00Z',
            location: 'Library',
            proposedAt: '2026-11-19T15:00:00Z',
            proposedLocation: 'Student centre',
            proposedBy: 'other',
          ),
        ),
      );
      await _open(tester, adapter, meetingPath(_listing, _interaction));
      expect(find.byKey(const Key('meeting-accept')), findsOneWidget);
      await _snapshot('meeting_proposal');
      await tester.tap(find.byKey(const Key('meeting-change')));
      await tester.pumpAndSettle();
      await _snapshot('meeting_form');
      final dismiss = find.byKey(const Key('meeting-form-cancel'));
      await tester.ensureVisible(dismiss);
      await tester.tap(dismiss);
      await tester.pumpAndSettle();

      final cancel = find.byKey(const Key('meeting-cancel'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('goldens/interaction_cancellation.png'),
      );
      await tester.tap(find.byKey(const Key('interaction-cancel-keep')));
      await tester.pumpAndSettle();

      expect(find.byType(MeetingScreen), findsOneWidget);
      expect(find.byKey(const Key('meeting-accept')), findsOneWidget);
      expect(
        adapter.sent.where((request) => request.path.endsWith('/transition')),
        isEmpty,
      );
    });
  });

  for (final narrow in [false, true]) {
    testWidgets('RU meeting proposal in ${narrow ? 'dark' : 'light'}', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 11, 16, 15);
      await withClock(Clock(() => now), () async {
        final adapter = meeting.meetingServer(
          participation: meeting.participationJson,
          listing: listingJson(author: 'other')..['title'] = 'Настольная лампа',
          cities: pageJson([
            {
              'id': 'city-moscow',
              'code': 'moscow',
              'name': 'Москва',
              'timezone': 'Europe/Moscow',
            },
          ]),
        );
        await _open(
          tester,
          adapter,
          meetingPath(_listing, _interaction),
          settings: AppSettings(
            language: AppLanguage.russian,
            themeMode: narrow ? ThemeMode.dark : ThemeMode.light,
          ),
        );
        await tester.tap(find.byKey(const Key('meeting-propose')));
        await tester.pumpAndSettle();
        if (narrow) {
          tester.view.physicalSize = const Size(320, 640);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
        }
        await _snapshot(
          narrow ? 'meeting_form_ru_large_dark' : 'meeting_form_ru',
        );

        final send = find.byKey(const Key('meeting-send'));
        if (narrow) {
          await tester.ensureVisible(send);
          await tester.pumpAndSettle();
          expect(send.hitTestable(), findsOneWidget);
          await _snapshot('meeting_form_ru_large_dark_actions');
          for (final (key, dialog) in [
            ('meeting-date', DatePickerDialog),
            ('meeting-time', TimePickerDialog),
          ]) {
            final field = find.byKey(Key(key));
            await tester.ensureVisible(field);
            await tester.pumpAndSettle();
            await tester.tap(field);
            await tester.pumpAndSettle();
            expect(find.byType(dialog), findsOneWidget);
            final cancel = find.descendant(
              of: find.byType(dialog),
              matching: find.text('Отмена'),
            );
            expect(cancel.hitTestable(), findsOneWidget);
            await tester.tap(cancel);
            await tester.pumpAndSettle();
          }
        } else {
          now = now.add(const Duration(days: 2));
          await tester.tap(send);
          await tester.pumpAndSettle();
          expect(find.text('Укажите место встречи.'), findsOneWidget);
          expect(find.text('Нельзя выбрать время в прошлом.'), findsOneWidget);
          await _snapshot('meeting_form_ru_errors');
        }
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('lesson options in dark sage', (tester) async {
    await withClock(Clock.fixed(_date), () async {
      await _open(
        tester,
        lesson.skillServer(listing: skillListingJson(author: 'other')),
        '/listings/$_listing',
        settings: const AppSettings(
          language: AppLanguage.english,
          themeMode: ThemeMode.dark,
          paletteId: PaletteId.sage,
        ),
      );
      await lesson.tapVisible(tester, find.byKey(const Key('lesson-propose')));
      expect(find.byKey(const Key('lesson-slot-1')), findsOneWidget);
      await _snapshot('lesson_options');
      await _narrow(tester, action: 'lesson-submit');
    });
  });

  testWidgets('one confirmation is still waiting', (tester) async {
    final adapter = completion.noMeetingServer(
      listing: () => skillListingJson(author: 'other')
        ..['title'] = 'Разбор задач по Python',
      participation: completion.participationJson,
      state: () => completion.noMeetingJson(
        agreedAt: '2026-11-16T11:00:00Z',
        confirmedByMe: true,
        confirmations: [
          completion.confirmationJson(
            userJson['id']! as String,
            '2026-11-16T14:30:00Z',
          ),
        ],
      ),
    );
    await _open(
      tester,
      adapter,
      noMeetingPath(_listing, _interaction),
      settings: const AppSettings(language: AppLanguage.russian),
    );
    expect(find.byKey(const Key('no-meeting-waiting')), findsOneWidget);
    expect(find.byKey(const Key('no-meeting-completed')), findsNothing);
    await _snapshot('no_meeting_waiting');
    await _narrow(tester, action: 'no-meeting-refresh');
  });

  testWidgets('personal no-show reason', (tester) async {
    await withClock(Clock.fixed(_date), () async {
      final backend = no_show.FakeNoShowBackend();
      await _open(
        tester,
        FakeHttpAdapter(
          me: no_show.account(no_show.authorId),
          feed: pageJson([]),
        )..route(backend.reply),
        noShowPath(_listing, _interaction),
      );
      expect(find.byKey(const Key('no-show-submit')), findsOneWidget);
      await _snapshot('no_show_reason');
      await _narrow(tester, action: 'no-show-submit', field: 'no-show-reason');
    });
  });

  testWidgets('event vote before it opens', (tester) async {
    await withClock(Clock.fixed(_date), () async {
      final backend = no_show.FakeEventNoShowBackend(
        endsAt: _date.add(const Duration(hours: 1)),
      )..viewer = no_show.participantId;
      await _open(
        tester,
        FakeHttpAdapter(
          me: no_show.account(no_show.participantId),
          feed: pageJson([]),
        )..route(backend.reply),
        eventNoShowPath('event-1'),
      );
      expect(
        find.byKey(const Key('event-no-show-window-before')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('event-no-show-vote')), findsNothing);
      await _snapshot('event_no_show_before');
    });
  });
}

Future<void> _open(
  WidgetTester tester,
  FakeHttpAdapter adapter,
  String path, {
  AppSettings settings = const AppSettings(language: AppLanguage.english),
}) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(settings),
    adapter: adapter,
    overrides: [
      realtimeClientProvider.overrideWithValue(FakeCentrifugeClient()),
    ],
  );
  unawaited(container.read(appRouterProvider).push<void>(path));
  await tester.pumpAndSettle();
}

Future<void> _snapshot(String name) => expectLater(
  find.descendant(
    of: find.byType(FlowScaffold),
    matching: find.byType(Scaffold),
  ),
  matchesGoldenFile('goldens/$name.png'),
);

Future<void> _narrow(
  WidgetTester tester, {
  required String action,
  String? field,
}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpAndSettle();
  if (field != null) {
    final input = find.byKey(Key(field));
    await tester.ensureVisible(input);
    await tester.enterText(input, 'The meeting did not take place.');
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
  }
  final button = find.byKey(Key(action));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  expect(button.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

import 'dart:async';

import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'help_fixtures.dart';
import 'lesson_fixtures.dart';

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

  final deadline = DateTime.utc(2030, 2, 5, 17);
  final applicant = userJson['id']! as String;
  final cases = [
    (
      name: 'skill_visitor',
      settings: const AppSettings(language: AppLanguage.russian),
      listing: skillListingJson(author: 'other')
        ..['title'] = 'Разбор задач по Python'
        ..['description'] = 'Разберём задачи и типичные ошибки перед зачётом.'
        ..['preferred_format'] = 'online'
        ..['tags'] = ['python', 'алгоритмы'],
      incoming: <Map<String, Object?>>[],
      mine: <Map<String, Object?>>[],
      present: 'lesson-propose',
      absent: 'help-respond',
    ),
    (
      name: 'help_author',
      settings: const AppSettings(language: AppLanguage.russian),
      listing: helpListingJson(
        title: 'Помогите перевезти книги',
        description: 'Нужно донести две коробки до входа в корпус.',
        relevantUntil: deadline,
      )..['help_location'] = 'Главный корпус',
      incoming: [helpInteractionJson(participantName: 'Саша Соколова')],
      mine: <Map<String, Object?>>[],
      present: 'help-select-request-1',
      absent: 'help-respond',
    ),
    (
      name: 'help_applicant',
      settings: const AppSettings(
        language: AppLanguage.english,
        themeMode: ThemeMode.dark,
      ),
      listing: helpListingJson(author: 'other', relevantUntil: deadline),
      incoming: <Map<String, Object?>>[],
      mine: [helpParticipationJson(participant: applicant)],
      present: 'help-relevant-until',
      absent: 'help-respond',
    ),
    (
      name: 'help_accepted',
      settings: const AppSettings(
        language: AppLanguage.english,
        themeMode: ThemeMode.dark,
        paletteId: PaletteId.peach,
      ),
      listing: helpListingJson(
        author: 'other',
        status: 'busy',
        relevantUntil: deadline,
      ),
      incoming: <Map<String, Object?>>[],
      mine: [
        helpParticipationJson(
          participant: applicant,
          status: 'accepted',
          listingStatus: 'busy',
          executor: true,
        ),
      ],
      present: 'help-executor-request-1',
      absent: 'help-respond',
    ),
    (
      name: 'help_expired',
      settings: const AppSettings(language: AppLanguage.russian),
      listing: helpListingJson(
        author: 'other',
        status: 'expired',
        title: 'Помогите перевезти книги',
        description: 'Нужно донести две коробки до входа в корпус.',
        relevantUntil: DateTime.utc(2026, 2, 5, 17),
      ),
      incoming: <Map<String, Object?>>[],
      mine: <Map<String, Object?>>[],
      present: 'help-relevant-until',
      absent: 'help-respond',
    ),
  ];

  for (final state in cases) {
    testWidgets('service detail ${state.name}', (tester) async {
      tester.view.physicalSize = const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      final adapter =
          FakeHttpAdapter(
            feed: pageJson([state.listing]),
            photos: const {'items': []},
          )..route(
            (request) => switch (request.path) {
              '/api/v1/listings/listing-1/interactions' => jsonBody(
                200,
                pageJson(state.incoming),
              ),
              '/api/v1/listings/reservations/mine' => jsonBody(
                200,
                pageJson(state.mine),
              ),
              '/api/v1/listings/listing-1' => jsonBody(200, state.listing),
              '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
              '/api/v1/university/cities' => jsonBody(200, citiesJson),
              _ => problemBody(404, 'not_found'),
            },
          );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(state.settings),
        adapter: adapter,
      );
      unawaited(
        container.read(appRouterProvider).push<void>('/listings/listing-1'),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(Key(state.present)), findsOneWidget);
      expect(find.byKey(Key(state.absent)), findsNothing);
      if (state.mine.isNotEmpty) {
        expect(find.text('Cancel request or reservation'), findsOneWidget);
      }
      await expectLater(
        find.byType(Scaffold).first,
        matchesGoldenFile('goldens/${state.name}.png'),
      );

      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

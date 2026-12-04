import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/campus_reference/reference_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  Future<void> mount(WidgetTester tester, FakeHttpAdapter adapter) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    final router = GoRouter(
      initialLocation: campusReferencePath,
      routes: [
        GoRoute(
          path: campusReferencePath,
          builder: (_, _) => const CampusReferenceScreen(),
          routes: [
            GoRoute(
              path: 'fragments/:id',
              builder: (_, state) =>
                  ReferenceFragmentScreen(id: state.pathParameters['id']!),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [campusApiProvider.overrideWithValue(CampusApi(dio))],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
  }

  Future<void> ask(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), 'Library hours?');
    await tester.tap(find.widgetWithText(FilledButton, 'Ask'));
    await tester.pumpAndSettle();
  }

  testWidgets('full-text fallback opens a versioned official fragment', (
    tester,
  ) async {
    const source = {
      'id': 'opening-hours',
      'source': 'official',
      'title': 'Library rules',
      'text': 'The library opens at nine.',
      'version': 2,
    };
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'mode': 'search',
        'citations': [source],
      })
      ..reply(200, source);

    await mount(tester, adapter);
    await ask(tester);
    expect(find.text('Full-text results'), findsOneWidget);
    expect(find.textContaining('Official source'), findsOneWidget);
    await tester.tap(find.text('Library rules'));
    await tester.pumpAndSettle();
    expect(find.text('Version 2'), findsOneWidget);
    expect(find.text(source['text']! as String), findsOneWidget);
  });

  testWidgets('no answer opens an editable forum draft after section choice', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'mode': 'no_answer',
        'citations': <Object?>[],
        'draft': {'title': 'Library hours?', 'body': 'Library hours?'},
      })
      ..reply(200, {
        'items': [
          {
            'id': 'study',
            'name': 'Study',
            'name_ru': 'Учёба',
            'dormitory_id': null,
            'faculty_id': null,
            'archived': false,
            'can_create': true,
          },
        ],
      });
    await mount(tester, adapter);
    await ask(tester);
    expect(
      find.text('There is no answer in the rules or on the forum.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ask on the forum'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Study'));
    await tester.pumpAndSettle();
    expect(find.text('New topic'), findsOneWidget);
    expect(find.text('Library hours?'), findsNWidgets(3));
    expect(adapter.sent.map((request) => request.path), [
      '/api/v1/campus-reference/questions',
      '/api/v1/forum/sections',
    ]);
  });
}

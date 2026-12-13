import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/forum/forum_screens.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

void main() {
  test('forum notifications open their topic', () {
    for (final type in ['forum.topic_reply', 'forum.comment_reply']) {
      expect(
        notificationRoute(type, {'topic_id': 'topic'}),
        '/forum/topics/topic',
      );
      expect(notificationRoute(type, {}), isNull);
    }
  });

  testWidgets(
    'a closed discussion displays its quoted reply without a composer',
    (tester) async {
      const createdAt = '2026-12-04T10:00:00Z';
      final adapter = FakeHttpAdapter()
        ..reply(200, {
          'id': 'topic',
          'section_id': 'section',
          'author_id': 'author',
          'title': 'Library hours',
          'body': 'When does the library open?',
          'status': 'published',
          'hide_source': null,
          'created_at': createdAt,
          'edited_at': null,
          'solved': true,
          'closed': true,
          'pinned_until': null,
          'can_edit': false,
          'can_delete': false,
          'can_solve': false,
          'can_close': false,
          'can_pin': false,
          'can_hide': false,
          'can_reply': false,
        })
        ..reply(200, {
          'items': [
            {
              'id': 'child',
              'parent_id': 'parent',
              'author_id': 'student',
              'author_name': 'Student',
              'body': 'It opens at nine.',
              'quote': 'The hours changed last week.',
              'status': 'published',
              'hide_source': null,
              'created_at': createdAt,
              'edited_at': null,
              'can_edit': false,
              'can_delete': false,
              'can_hide': false,
            },
          ],
        });
      final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
        ..httpClientAdapter = adapter;
      addTearDown(dio.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [campusApiProvider.overrideWithValue(CampusApi(dio))],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ForumTopicScreen(id: 'topic'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Library hours'), findsOneWidget);
      expect(find.text('Solved · Closed'), findsOneWidget);
      expect(find.text('The hours changed last week.'), findsOneWidget);
      expect(find.text('It opens at nine.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Reply'), findsNothing);
    },
  );
  testWidgets('closed forum topic opens count-only reactions for a reader', (
    tester,
  ) async {
    const topic = '/api/v1/forum/topics/topic';
    const reactions = '$topic/reactions';
    final adapter = FakeHttpAdapter()
      ..route(
        (options) => switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          topic => jsonBody(200, {
            'id': 'topic',
            'section_id': 'section',
            'author_id': 'author',
            'title': 'Synthetic forum topic',
            'body': 'Read only',
            'status': 'published',
            'hide_source': null,
            'created_at': '2026-12-13T13:00:00Z',
            'edited_at': null,
            'solved': false,
            'closed': true,
            'pinned_until': null,
            'can_edit': false,
            'can_delete': false,
            'can_solve': false,
            'can_close': false,
            'can_pin': false,
            'can_hide': false,
            'can_reply': false,
          }),
          reactions => jsonBody(200, {
            'counts': [
              {'kind': 'like', 'count': 3},
            ],
            'own_kind': null,
            'can_react': false,
          }),
          _ => jsonBody(200, {'items': <Object?>[], 'next_page': null}),
        },
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    container.read(appRouterProvider).go(forumTopicPath('topic'));
    await tester.pumpAndSettle();
    expect(adapter.sent.where((r) => r.path == reactions), isEmpty);
    await tester.tap(find.text('Reactions'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('publication-reaction-count-like')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('publication-reaction-action-like')),
      findsNothing,
    );
    expect(adapter.sent.where((r) => r.path == reactions).single.method, 'GET');
    expect(adapter.sent.where((r) => r.path == '$topic/reaction'), isEmpty);
  });
}

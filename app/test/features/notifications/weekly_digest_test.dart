import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/notifications/presentation/weekly_digest_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const id = '01890a5d-ac96-774b-bcce-b302099a8061';

  test('only a digest notification with a valid ID opens the digest', () {
    expect(
      notificationRoute('campus.weekly_digest', {'digest_id': id}),
      '/digest/$id',
    );
    expect(
      notificationRoute('campus.weekly_digest', {'digest_id': '../'}),
      isNull,
    );
    expect(notificationRoute('status.changed', {'digest_id': id}), isNull);
  });

  testWidgets('shows the three localized sections and opens every item', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const WeeklyDigestScreen(id: id),
        ),
        for (final path in ['/listings/:id', '/forum/topics/:id'])
          GoRoute(
            path: path,
            builder: (_, state) => Scaffold(body: Text(state.uri.path)),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          weeklyDigestProvider(id).overrideWith(
            (_) => DigestOutput(
              weekStart: '2026-12-07',
              timezone: 'Europe/Moscow',
              events: [
                DigestEntry(
                  id: 'event',
                  title: 'Концерт',
                  at: DateTime.utc(2026, 12, 8),
                ),
              ],
              purchases: [
                DigestEntry(
                  id: 'purchase',
                  title: 'Чай',
                  at: DateTime.utc(2026, 12, 9),
                ),
              ],
              topics: const [
                DigestTopic(id: 'topic', title: 'Вопрос', replies: 3),
              ],
            ),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('ru'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Еженедельный дайджест'), findsOneWidget);
    expect(find.text('Ближайшие мероприятия'), findsOneWidget);
    expect(find.text('Открытые совместные закупки'), findsOneWidget);
    expect(find.text('Популярные обсуждения общежития'), findsOneWidget);
    expect(find.text('3 ответа'), findsOneWidget);

    for (final (title, path) in [
      ('Концерт', '/listings/event'),
      ('Чай', '/listings/purchase'),
      ('Вопрос', '/forum/topics/topic'),
    ]) {
      final entry = find.text(title);
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text(path), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
    }
  });
}

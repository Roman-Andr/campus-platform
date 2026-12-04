import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/discussion_summary/discussion_summary.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  const id = '019352bc-0700-7000-8000-000000000001';

  test('restores known people without reinterpreting their names', () {
    const summary = SummaryOutput(
      text: '[P1] met [P11] and [P2]. [E1]',
      names: {'[P1]': 'Name [P2]', '[P2]': 'Alex', '[E1]': 'hidden'},
    );
    expect(restoreSummaryNames(summary), 'Name [P2] met [P11] and Alex. [E1]');
  });

  Future<void> display(
    WidgetTester tester,
    FakeHttpAdapter server, {
    String language = 'en',
  }) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = server
      ..interceptors.add(IdempotencyKeyInterceptor());
    addTearDown(dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [campusApiProvider.overrideWithValue(CampusApi(dio))],
        child: MaterialApp(
          locale: Locale(language),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: DiscussionSummaryButton(
              objectId: id,
              source: SummarySource.forumTopic,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('requests a summary on tap and restores names in the dialog', (
    tester,
  ) async {
    final server = FakeHttpAdapter()
      ..reply(200, {
        'text': '[P1] забронирует аудиторию.',
        'names': {'[P1]': 'Мария'},
      });
    await display(tester, server, language: 'ru');
    expect(server.sent, isEmpty);
    await tester.tap(find.text('Кратко о главном'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      'Мария забронирует аудиторию.',
    );
    final request = server.sent.single;
    expect(request.path, '/api/v1/discussion-summaries');
    expect(request.headers, isNot(contains(idempotencyKeyHeader)));
    expect(request.json, {
      'object_id': id,
      'source': 'forum_topic',
      'language': 'ru',
    });
  });

  testWidgets('shows the localized consent error without opening a summary', (
    tester,
  ) async {
    final server = FakeHttpAdapter()
      ..reply(403, {
        'type': 'urn:problem:campus:ai-consent-required',
        'title': 'AI provider consent required',
        'status': 403,
        'code': 'ai-consent-required',
      });
    await display(tester, server);
    await tester.tap(find.text('At a glance'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text('Allow sending requests to the AI provider to get a summary.'),
      findsOneWidget,
    );
  });
}

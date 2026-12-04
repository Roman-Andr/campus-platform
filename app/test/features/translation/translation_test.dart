import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/translation/application/translation.dart';
import 'package:campus/src/features/translation/presentation/translatable_text.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  test('translation is offered only for a dominant foreign alphabet', () {
    expect(needsTranslation('Привет, кампус!', 'en'), isTrue);
    expect(needsTranslation('Hello, campus!', 'ru'), isTrue);
    expect(needsTranslation('Привет https://campus.test', 'ru'), isFalse);
    expect(needsTranslation('Hello @кампус', 'en'), isFalse);
    expect(needsTranslation('123 🙂', 'en'), isFalse);
    expect(needsTranslation('AB АБ', 'en'), isFalse);
  });

  const original = 'Привет, кампус!';
  const translated = 'Hello, campus!';
  const id = '019352bc-0700-7000-8000-000000000001';

  Future<void> display(
    WidgetTester tester, {
    required FakeHttpAdapter server,
    required Future<bool> Function() available,
    String language = 'en',
    String text = original,
    String? objectId = id,
  }) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = server
      ..interceptors.add(IdempotencyKeyInterceptor());
    addTearDown(dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          campusApiProvider.overrideWithValue(CampusApi(dio)),
          translationAvailableProvider.overrideWith((_) => available()),
        ],
        child: MaterialApp(
          locale: Locale(language),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TranslatableText(
              original: text,
              objectId: objectId,
              source: TranslationSource.chatMessage,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'requests translation with the interface language and toggles back',
    (tester) async {
      final server = FakeHttpAdapter()..reply(200, {'text': translated});
      await display(tester, server: server, available: () async => true);
      expect(find.text(original), findsOneWidget);
      expect(server.sent, isEmpty);

      await tester.tap(find.text('Translate'));
      await tester.pumpAndSettle();
      expect(find.text(original), findsNothing);
      expect(find.text(translated), findsOneWidget);
      final sent = server.sent.single;
      expect(sent.path, '/api/v1/translations');
      expect(sent.headers, isNot(contains(idempotencyKeyHeader)));
      expect(sent.json, {
        'source': 'chat_message',
        'object_id': id,
        'target_language': 'en',
      });

      await tester.tap(find.text('Show original'));
      await tester.pumpAndSettle();
      expect(find.text(original), findsOneWidget);
      expect(find.text(translated), findsNothing);
      expect(server.sent, hasLength(1));
    },
  );

  testWidgets('hides the action when AI is unavailable', (tester) async {
    final server = FakeHttpAdapter();
    await display(tester, server: server, available: () async => false);
    expect(find.text(original), findsOneWidget);
    expect(find.text('Translate'), findsNothing);
    expect(server.sent, isEmpty);
  });

  testWidgets('hides the action for matching text and unsent messages', (
    tester,
  ) async {
    final server = FakeHttpAdapter();
    Future<bool> unexpected() async {
      fail('Availability is irrelevant to this text');
    }

    await display(
      tester,
      server: server,
      available: unexpected,
      language: 'ru',
    );
    expect(find.text(original), findsOneWidget);
    expect(find.text('Перевести'), findsNothing);
    await display(
      tester,
      server: server,
      available: unexpected,
      objectId: null,
    );
    expect(find.text('Translate'), findsNothing);
  });

  testWidgets('explains a provider failure and hides the Russian action', (
    tester,
  ) async {
    final server = FakeHttpAdapter()..replyProblem(503, 'ai-unavailable');
    var checks = 0;
    await display(
      tester,
      server: server,
      available: () async => checks++ == 0,
      language: 'ru',
      text: translated,
    );

    await tester.tap(find.text('Перевести'));
    await tester.pumpAndSettle();
    expect(find.text('Перевести'), findsNothing);
    expect(find.text(translated), findsOneWidget);
    expect(find.text('Перевод временно недоступен.'), findsOneWidget);
    expect(server.sent.single.json['target_language'], 'ru');
  });
}

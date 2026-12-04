import 'dart:async';

import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/presentation/chat_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:campus/src/features/skill_matches/application/skill_matches.dart';
import 'package:campus/src/features/skill_matches/presentation/skill_matches_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../chat/chat_fixtures.dart';
import '../public_profile/public_profile_fixtures.dart';

const _endpoint = '/api/v1/me/skill-matches';
const _first = '01890a5d-ac96-774b-bcce-b302099a8059';
const _second = '01890a5d-ac96-774b-bcce-b302099a8061';

Map<String, Object?> _match(
  String id,
  String firstName, {
  String canName = 'Guitar',
  String wantsName = 'Python',
  String? viewerTagName,
}) => SkillMatchOutput(
  id: id,
  firstName: firstName,
  lastName: 'Petrova',
  avatarUrl: null,
  can: [
    SkillMatchTagOutput(
      id: 'guitar',
      code: 'guitar',
      name: canName,
      viewerTagName: viewerTagName,
    ),
  ],
  wants: [SkillMatchTagOutput(id: 'python', code: 'python', name: wantsName)],
).toJson();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeHttpAdapter adapter;
  late bool hidden;
  late bool empty;
  late Map<String, Object?> firstMatch;

  setUp(() {
    hidden = false;
    empty = false;
    firstMatch = _match(_first, 'Maria');
    adapter = FakeHttpAdapter(skillMatches: null)
      ..route((options) {
        switch ((options.method, options.path)) {
          case ('GET', _endpoint):
            final afterFirst = options.queryParameters['cursor'] == 'next';
            return jsonBody(200, {
              'items': [
                if (!empty && !hidden && !afterFirst) firstMatch,
                if (!empty && (afterFirst || hidden)) _match(_second, 'Anna'),
              ],
              'next_page': empty || hidden || afterFirst ? null : 'next',
            });
          case ('PUT', '$_endpoint/$_first/hidden'):
            hidden = true;
            return jsonBody(204);
          case (_, '/api/v1/auth/token/refresh'):
            return jsonBody(200, tokensJson(1));
          default:
            return problemBody(404, 'not_found');
        }
      });
  });

  test('loads the cursor page and updates the preview after hiding', () async {
    final container = ProviderContainer(
      overrides: apiOverrides(adapter: adapter, secure: signedInStorage),
    );
    addTearDown(container.dispose);
    final full = skillMatchesProvider(false);
    final preview = skillMatchesProvider(true);
    await container.read(authStatusProvider.future);
    final fullListener = container.listen(full, (_, _) {});
    final previewListener = container.listen(preview, (_, _) {});
    addTearDown(fullListener.close);
    addTearDown(previewListener.close);

    // The authenticated profile may still be loading on the first read.
    await container.read(myProfileProvider.future);
    final initial = await container.read(full.future);
    expect(initial.items.map((match) => match.id), [_first]);
    await container.read(preview.future);
    await container.read(full.notifier).more();
    expect(container.read(full).value!.items.map((match) => match.id), [
      _first,
      _second,
    ]);
    expect(container.read(full).value!.nextPage, isNull);
    await container.read(hideSkillMatchProvider)(_first);
    expect((await container.read(full.future)).items.single.id, _second);
    expect((await container.read(preview.future)).items.single.id, _second);
    final put = adapter.sent.singleWhere((request) => request.method == 'PUT');
    expect(put.headers['Idempotency-Key'], isNotEmpty);
  });

  test('decodes exact and semantic tags on the same card', () {
    final match = SkillMatchOutput.fromJson(
      _match(_first, 'Maria', viewerTagName: 'Acoustic guitar'),
    );

    expect(match.can.single.viewerTagName, 'Acoustic guitar');
    expect(match.wants.single.viewerTagName, isNull);
  });

  for (final (language, canName, viewerTagName, wantsName, can, wants) in [
    (
      AppLanguage.english,
      'Higher mathematics',
      'Calculus',
      'Git',
      'Can teach: Higher mathematics ≈ Calculus',
      'Wants to learn: Git',
    ),
    (
      AppLanguage.russian,
      'Высшая математика',
      'Матан',
      'Гит',
      'Умеет: Высшая математика ≈ Матан',
      'Хочет научиться: Гит',
    ),
  ]) {
    testWidgets('marks semantic tags in the ${language.name} card', (
      tester,
    ) async {
      firstMatch = _match(
        _first,
        'Maria',
        canName: canName,
        wantsName: wantsName,
        viewerTagName: viewerTagName,
      );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(AppSettings(language: language)),
        adapter: adapter,
      );
      unawaited(
        container.read(appRouterProvider).push<void>(AppRoutes.skillMatches),
      );
      await tester.pumpAndSettle();

      expect(find.text(can), findsOneWidget);
      expect(find.text(wants), findsOneWidget);
    });
  }

  testWidgets('an empty feed has no matches section', (tester) async {
    empty = true;
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
    );
    expect(find.text('Skill matches'), findsNothing);
    expect(find.text('All matches'), findsNothing);
  });

  testWidgets('feed opens all matches, a profile and a personal chat', (
    tester,
  ) async {
    final chatApi = FakeChatApi(
      chats: [chatJson(id: testChatId, listingId: null)],
    );
    final profileApi = FakePublicProfileApi();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: adapter,
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(chatApi),
        publicProfileApiProvider.overrideWithValue(profileApi),
      ],
    );
    final router = container.read(appRouterProvider);
    await tester.scrollUntilVisible(
      find.text('All matches'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(SkillMatchesPreview), findsOneWidget);
    await tester.tap(find.text('All matches'));
    await tester.pumpAndSettle();

    expect(find.byType(SkillMatchesScreen), findsOneWidget);
    expect(find.text('Can teach: Guitar'), findsOneWidget);
    expect(find.text('Wants to learn: Python'), findsOneWidget);
    await tester.tap(find.text('Maria Petrova'));
    await tester.pumpAndSettle();
    expect(profileApi.profileCalls, [_first]);
    router.pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hide suggestion'));
    await tester.pumpAndSettle();
    expect(find.text('Maria Petrova'), findsNothing);
    expect(find.text('Anna Petrova'), findsOneWidget);

    await tester.tap(find.text('Write a message'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(chatApi.createCalls.single.recipientId, _second);
    expect(chatApi.createCalls.single.listingId, isNull);
  });
}

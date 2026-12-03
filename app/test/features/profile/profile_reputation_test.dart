import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/profile/application/profile_reputation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'reputation_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final userId = userJson['id']! as String;
  final path = reputationPath(userId);

  test('the generated client returns the latest server aggregates', () async {
    var completed = 12;
    final server = FakeHttpAdapter()
      ..route(
        (options) => switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          _ when options.path == path => jsonBody(
            200,
            reputationJson(userId, rating: 4.67, completed: completed),
          ),
          _ => throw StateError('Unexpected ${options.path}'),
        },
      );
    final container = ProviderContainer(
      overrides: apiOverrides(adapter: server, secure: signedInStorage),
    );
    addTearDown(container.dispose);
    await container.read(authStatusProvider.future);
    final provider = profileReputationProvider(userId);
    container.listen(provider, (_, _) {});
    final initial = await container.read(provider.future);
    expect(initial.rating, 4.67);
    expect(initial.ratingState, ProfileReputationOutputRatingState.rated);
    expect(initial.completedInteractions, 12);
    expect(initial.cancelledAfterAcceptance, 2);
    expect(initial.lateCancellations, 3);
    expect(initial.noShows, 1);
    expect(initial.tags?.single.tag, 'punctual');

    completed = 13;
    expect(
      (await container.refresh(provider.future)).completedInteractions,
      13,
    );
    expect(
      server.sent.where((request) => request.path == path).map((r) => r.method),
      ['GET', 'GET'],
    );
  });

  testWidgets('my profile shows localized reputation and refreshes it', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('ru')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(960, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    num? rating;
    var completed = 12;
    final server = FakeHttpAdapter()
      ..route(
        (options) => switch (options.path) {
          '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
          _ when options.path == path => jsonBody(
            200,
            reputationJson(userId, rating: rating, completed: completed),
          ),
          _ => throw StateError('Unexpected ${options.path}'),
        },
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    container.read(appRouterProvider).go(AppRoutes.profile);
    await tester.pumpAndSettle();

    expect(find.text('Мало оценок'), findsOneWidget);
    expect(find.text('3 оценки учтены'), findsOneWidget);
    expect(find.text('Завершённые взаимодействия: 12'), findsOneWidget);
    expect(find.text('Неявки: 1'), findsOneWidget);
    expect(find.text('Отмены после принятия: 2'), findsOneWidget);
    expect(find.text('Поздние отмены: 3'), findsOneWidget);
    expect(find.text('Пунктуально · 4'), findsOneWidget);

    rating = 4.67;
    completed = 13;
    unawaited(
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
    );
    await tester.pumpAndSettle();

    expect(find.text('Мало оценок'), findsNothing);
    expect(find.text('Рейтинг 4,67 из 5'), findsOneWidget);
    expect(find.text('4 оценки учтены'), findsOneWidget);
    expect(find.text('Завершённые взаимодействия: 13'), findsOneWidget);
  });
}

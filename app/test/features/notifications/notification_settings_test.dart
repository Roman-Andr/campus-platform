import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/features/notifications/application/notification_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import 'fixtures.dart';

void main() {
  late FakeHttpAdapter server;
  late ProviderContainer container;

  setUp(() {
    server = FakeHttpAdapter();
    final dio = createApiDio(
      config: testApiConfig,
      client: testClientInfo,
      language: () => 'en',
      status: ApiStatusInterceptor(
        onReachable: () {},
        onUnreachable: () {},
        onUpdateRequired: (_) {},
      ),
      adapter: server,
    );
    addTearDown(dio.close);
    container = ProviderContainer.test(
      overrides: [
        campusApiProvider.overrideWithValue(CampusApi(dio)),
        authStatusProvider.overrideWithBuild(
          (_, _) => AuthenticationStatus.authenticated,
        ),
      ],
    );
  });

  test('retries a lost response with the same body and key', () async {
    server.reply(200, notificationSettingsJson());
    for (
      var attempt = 0;
      attempt <= testApiConfig.retryDelays.length;
      attempt++
    ) {
      server.failConnection();
    }
    server.reply(200, notificationSettingsJson(version: 4, messages: false));
    await container.read(authStatusProvider.future);
    container.listen(notificationSettingsProvider, (_, _) {});
    await container.read(notificationSettingsProvider.future);
    final controller = container.read(notificationSettingsProvider.notifier);
    const patch = NotificationSettingsPatch(
      version: 3,
      types: {'message.received': false},
    );

    await expectLater(
      controller.save(patch),
      throwsA(
        isA<Object>().having(ApiFailure.from, 'failure', isA<NetworkFailure>()),
      ),
    );
    expect(
      container.read(notificationSettingsProvider).requireValue.settings.types,
      {'message.received': true},
    );
    await controller.save(patch);

    final writes = server.sent.where((request) => request.method == 'PATCH');
    expect(writes, hasLength(testApiConfig.retryDelays.length + 2));
    for (final write in writes) {
      expect(write.path, notificationSettingsPath);
      expect(write.json, patch.toJson());
      expect(write.headers[idempotencyKeyHeader], isNotEmpty);
      expect(
        write.headers[idempotencyKeyHeader],
        writes.first.headers[idempotencyKeyHeader],
      );
    }
    final saved = container.read(notificationSettingsProvider).requireValue;
    expect(saved.settings.version, 4);
    expect(saved.settings.types, {'message.received': false});
  });

  test(
    'leaves the confirmed snapshot intact when the server denies mute',
    () async {
      server.reply(200, notificationSettingsJson(muted: ['other']));
      server.replyProblem(403, 'notification_chat_forbidden');
      await container.read(authStatusProvider.future);
      container.listen(notificationSettingsProvider, (_, _) {});
      await container.read(notificationSettingsProvider.future);
      final controller = container.read(notificationSettingsProvider.notifier);

      await expectLater(
        controller.save(
          const NotificationSettingsPatch(
            version: 3,
            mutedChatIds: ['other', 'unavailable'],
          ),
        ),
        throwsA(
          isA<Object>().having(
            ApiFailure.from,
            'failure',
            isA<ProblemFailure>().having(
              (error) => error.code,
              'code',
              ProblemCode.notificationChatForbidden,
            ),
          ),
        ),
      );

      expect(server.sent.map((request) => request.method), ['GET', 'PATCH']);
      final confirmed = container
          .read(notificationSettingsProvider)
          .requireValue;
      expect(confirmed.busy, isFalse);
      expect(confirmed.settings.mutedChatIds, ['other']);
    },
  );
}

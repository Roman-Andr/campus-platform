import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/realtime/realtime_channel.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/notifications/application/desktop_notification_runtime.dart';
import 'package:campus/src/features/notifications/data/desktop_notifications.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../chat/chat_fixtures.dart';
import 'fixtures.dart';

class _DesktopNotifications extends DesktopNotifications {
  final bodies = <String>[];
  VoidCallback? open;

  @override
  Future<void> start(AppLocalizations strings) async {}

  @override
  Future<void> clear() async => open = null;

  @override
  Future<void> show({
    required String id,
    required String body,
    required AppLocalizations strings,
    required VoidCallback open,
  }) async {
    bodies.add(body);
    this.open = open;
  }
}

void main() {
  testWidgets('a desktop publication resolves the inbox and opens the chat', (
    tester,
  ) async {
    const id = '01890a5d-ac96-774b-bcce-b302099a8061';
    final realtime = FakeCentrifugeClient();
    final platform = _DesktopNotifications();
    final api =
        FakeHttpAdapter(
          notifications: notificationPage([
            {
              ...notificationJson(
                id: id,
                sequence: 1,
                type: 'message.received',
                en: 'A new chat message',
              ),
              'params': {'chat_id': testChatId},
            },
          ]),
        )..route((request) {
          if (request.path == '/api/v1/realtime/subscription-token') {
            return jsonBody(200, {
              'token': 'subscription-token',
              'expires_at': '2030-01-01T00:00:00Z',
              'channel': (request.data! as Map<String, Object?>)['channel'],
            });
          }
          if (request.path == '/api/v1/notifications/read') {
            return jsonBody(200, {'sequence': 1, 'unread_count': 0});
          }
          if (request.path == '/api/v1/auth/token/refresh') {
            return jsonBody(200, tokensJson(1));
          }
          throw StateError('Unexpected ${request.method} ${request.path}');
        });
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: api,
      overrides: [
        realtimeClientProvider.overrideWithValue(realtime),
        chatApiProvider.overrideWithValue(
          FakeChatApi(chats: [chatJson(id: testChatId)]),
        ),
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
      ],
    );
    final runtime = DesktopNotificationRuntime(container, platform);
    await runtime.start();
    await tester.pumpAndSettle();

    final channel = RealtimeChannel.personal(userJson['id']! as String).name;
    final subscription = realtime.getSubscription(channel)! as FakeSubscription;
    subscription.addPublication(
      offset: 1,
      data: {'notification_id': id, 'sequence': 1},
    );
    await tester.pumpAndSettle();
    expect(platform.bodies, isEmpty);

    const data = {
      'desktop_notification': {'id': id, 'sequence': 1},
    };
    subscription.addPublication(offset: 2, data: data);
    await tester.pumpAndSettle();
    subscription.addPublication(offset: 3, data: data);
    await tester.pumpAndSettle();
    expect(platform.bodies, ['A new chat message']);
    expect(platform.open, isNotNull);

    platform.open!();
    await tester.pumpAndSettle();
    expect(
      container.read(appRouterProvider).state.uri.path,
      AppRoutes.chatOf(testChatId),
    );

    await runtime.signingOut();
    expect(platform.open, isNull);
  });
}

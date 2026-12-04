import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart' show NetworkFailure;
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../chat/chat_fixtures.dart';
import 'fixtures.dart';

void main() {
  const otherChat = '01890a5d-ac96-774b-bcce-b302099a8061';
  const messageKey = ValueKey('message.received');
  late FakeHttpAdapter server;
  late Map<String, Object?> settings;
  late int? rejection;

  setUp(() {
    settings = notificationSettingsJson();
    rejection = null;
    server = FakeHttpAdapter(notifications: notificationPage([]))
      ..route((options) {
        if (options.path == '/api/v1/auth/token/refresh') {
          return jsonBody(200, tokensJson(1));
        }
        if (options.path == '/api/v1/realtime/subscription-token') {
          return jsonBody(200, {
            'token': 'subscription-token',
            'expires_at': '2030-01-01T00:00:00Z',
            'channel': (options.data! as Map<String, Object?>)['channel'],
          });
        }
        if (options.path != notificationSettingsPath) {
          throw StateError('Unexpected ${options.method} ${options.path}');
        }
        if (options.method == 'GET') return jsonBody(200, settings);
        final patch =
            jsonDecode(options.data! as String) as Map<String, Object?>;
        switch (rejection) {
          case 403:
            return problemBody(403, 'notification_chat_forbidden');
          case 409:
            settings = notificationSettingsJson(version: 4, quiet: false);
            return problemBody(409, 'notification_settings_version_conflict');
        }
        settings = {
          ...settings,
          'version': (settings['version']! as int) + 1,
          'types': {
            ...settings['types']! as Map<String, Object?>,
            ...?patch['types'] as Map<String, Object?>?,
          },
          'browser_types': {
            ...settings['browser_types']! as Map<String, Object?>,
            ...?patch['browser_types'] as Map<String, Object?>?,
          },
          'quiet_hours': {
            ...settings['quiet_hours']! as Map<String, Object?>,
            ...?patch['quiet_hours'] as Map<String, Object?>?,
          },
          for (final field in [
            'digest_in_app',
            'digest_email',
            'digest_email_locale',
          ])
            if (patch.containsKey(field)) field: patch[field],
          'muted_chat_ids':
              patch['muted_chat_ids'] ?? settings['muted_chat_ids'],
        };
        return jsonBody(200, settings);
      });
  });

  void configureViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openFromAccount(
    WidgetTester tester, {
    required bool russian,
  }) async {
    final link = find.text(
      russian ? 'Настройки уведомлений' : 'Notification settings',
    );
    await tap(tester, link);
  }

  Future<void> openSettings(
    WidgetTester tester, {
    bool russian = false,
    FakeChatApi? chats,
  }) async {
    configureViewport(tester);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        AppSettings(
          language: russian ? AppLanguage.russian : AppLanguage.english,
        ),
      ),
      adapter: server,
      overrides: [
        if (chats != null) ...[
          chatApiProvider.overrideWithValue(chats),
          appDatabaseProvider.overrideWithValue(createTestDatabase()),
          chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
        ],
      ],
    );
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    await openFromAccount(tester, russian: russian);
  }

  List<SentRequest> requests(String method) => [
    for (final request in server.sent)
      if (request.path == notificationSettingsPath && request.method == method)
        request,
  ];

  testWidgets('saves each digest channel independently', (tester) async {
    await openSettings(tester);
    final inApp = find.widgetWithText(SwitchListTile, 'In-app digest');
    final email = find.widgetWithText(SwitchListTile, 'Email digest');

    await tap(tester, inApp);
    await tap(tester, find.text('Save changes'));
    expect(settings['digest_in_app'], isFalse);
    expect(settings.containsKey('digest_email'), isFalse);
    expect(tester.widget<SwitchListTile>(email).value, isTrue);

    await tap(tester, email);
    await tap(tester, find.text('Save changes'));
    expect(settings['digest_email'], isFalse);
    expect(tester.widget<SwitchListTile>(inApp).value, isFalse);
  });

  testWidgets('saves browser notification types independently', (tester) async {
    await openSettings(tester);

    await tap(tester, find.text('Browser notification types'));
    final browserMessage = find.byKey(
      const ValueKey('browser:message.received'),
    );
    await tap(tester, browserMessage);
    await tap(tester, find.text('Save changes'));

    final patch = requests('PATCH').single.json;
    expect(patch, containsPair('browser_types', {'message.received': false}));
    expect(patch, isNot(contains('types')));
    expect(tester.widget<SwitchListTile>(browserMessage).value, isFalse);
  });

  testWidgets('the settings hub opens the inbox and preferences separately', (
    tester,
  ) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: server,
      overrides: [
        realtimeClientProvider.overrideWithValue(FakeCentrifugeClient()),
      ],
    );
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();

    await tap(tester, find.text('Notification inbox'));
    expect(find.text('No notifications yet'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await openFromAccount(tester, russian: false);
    expect(find.text('Quiet hours'), findsOneWidget);
  });

  testWidgets('opens settings from the inbox and returns to the inbox', (
    tester,
  ) async {
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: server,
      overrides: [
        realtimeClientProvider.overrideWithValue(FakeCentrifugeClient()),
      ],
    );
    await tap(tester, find.byKey(const Key('home-notifications')));
    await tap(tester, find.byTooltip('Notification settings'));
    expect(find.text('Quiet hours'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    expect(find.text('Notifications'), findsOneWidget);
  });

  testWidgets('shows the Android block and rereads it on resume', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('campus/android_push');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var allowed = false;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return switch (call.method) {
        'available' => true,
        'notificationsEnabled' => allowed,
        _ => throw StateError('Unexpected Android method: ${call.method}'),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await openSettings(tester);
    expect(
      find.textContaining('Push notifications are blocked'),
      findsOneWidget,
    );
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Delivery channels'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byKey(messageKey)).onChanged,
      isNotNull,
    );

    allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.textContaining('Push notifications are blocked'), findsNothing);
    expect(find.text('System push notifications allowed'), findsOneWidget);
    expect(methods, [
      'available',
      'notificationsEnabled',
      'available',
      'notificationsEnabled',
    ]);
  });

  testWidgets('lists accessible muted chats after a failed page request', (
    tester,
  ) async {
    settings = notificationSettingsJson(muted: [testChatId, otherChat]);
    final api = FakeChatApi(
      chats: [
        chatJson(id: 'unmuted-chat'),
        chatJson(id: testChatId, kind: 'event', listingTitle: 'Настолки'),
      ],
    )..listChatsPageLimit = 1;
    await openSettings(tester, russian: true, chats: api);
    api.listChatsError = const NetworkFailure();
    await tap(tester, find.text('Отключённые чаты'));
    expect(find.text('Не удалось загрузить отключённые чаты'), findsOneWidget);

    await tap(tester, find.text('Повторить'));
    expect(api.listChatsCalls, [null, null, 'unmuted-chat']);
    expect(find.text('Настолки'), findsOneWidget);
    expect(find.byKey(const ValueKey('muted-chat-$otherChat')), findsNothing);
    expect(find.byKey(const ValueKey('muted-chat-unmuted-chat')), findsNothing);
  });

  testWidgets('returns to the empty list after a confirmed unmute', (
    tester,
  ) async {
    settings = notificationSettingsJson(muted: [testChatId]);
    final api = FakeChatApi(
      chats: [
        chatJson(id: testChatId, kind: 'event', listingTitle: 'Board Games'),
      ],
    );
    await openSettings(tester, chats: api);
    await tap(tester, find.text('Muted chats'));
    await tap(tester, find.text('Board Games'));

    final mute = find.widgetWithText(SwitchListTile, 'Mute this chat');
    expect(tester.widget<SwitchListTile>(mute).value, isTrue);
    await tap(tester, mute);
    rejection = 403;
    await tap(tester, find.text('Save changes'));
    expect(find.text('Changes saved'), findsNothing);

    rejection = null;
    await tap(tester, find.text('Try again'));
    expect(requests('PATCH').last.json, {
      'version': 3,
      'muted_chat_ids': <String>[],
    });
    expect(find.text('Changes saved'), findsOneWidget);

    await tap(tester, find.byType(BackButton));
    expect(find.text('No muted chats'), findsOneWidget);
    expect(find.text('Board Games'), findsNothing);
  });

  testWidgets('edits wall time and types and reloads saved values in Russian', (
    tester,
  ) async {
    await openSettings(tester, russian: true);
    expect(
      find.text('Часовой пояс города: Asia/Yekaterinburg (UTC+5)'),
      findsOneWidget,
    );
    expect(find.text('08:00 (на следующий день)'), findsOneWidget);

    await tap(tester, find.text('Начало'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final dialog = find.byType(TimePickerDialog);
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '22');
    await tester.enterText(fields.at(1), '15');
    await tap(
      tester,
      find.descendant(of: dialog, matching: find.byType(TextButton)).last,
    );

    await tap(tester, find.byKey(messageKey));
    await tap(tester, find.text('Сохранить изменения'));
    expect(requests('PATCH').single.json, {
      'version': 3,
      'types': {'message.received': false},
      'quiet_hours': {'start': '22:15:00'},
    });
    expect(find.text('Изменения сохранены'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await openFromAccount(tester, russian: true);

    expect(requests('GET'), hasLength(2));
    expect(find.text('22:15'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byKey(messageKey)).value,
      isFalse,
    );

    await tap(tester, find.text('Включить тихие часы'));
    await tap(tester, find.text('Сохранить изменения'));
    expect(requests('PATCH').last.json, {
      'version': 4,
      'quiet_hours': {'enabled': false},
    });
  });

  testWidgets('opens from a chat, preserves other mutes and reports a denial', (
    tester,
  ) async {
    settings = notificationSettingsJson(muted: [otherChat]);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: server,
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(
          FakeChatApi(chats: [chatJson(id: testChatId, listingId: null)]),
        ),
        chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
      ],
    );
    container.read(appRouterProvider).go(AppRoutes.chatOf(testChatId));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Chat notifications'));

    final mute = find.widgetWithText(SwitchListTile, 'Mute this chat');
    await tap(tester, mute);
    await tap(tester, find.text('Save changes'));
    expect(requests('PATCH').single.json, {
      'version': 3,
      'muted_chat_ids': [testChatId, otherChat],
    });
    expect(find.text('Changes saved'), findsOneWidget);

    rejection = 403;
    await tap(tester, mute);
    await tap(tester, find.text('Save changes'));
    expect(requests('PATCH').last.json, {
      'version': 4,
      'muted_chat_ids': [otherChat],
    });
    expect(find.textContaining('Only members of this chat'), findsOneWidget);
    expect(find.text('Changes saved'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Chat notifications'));
    expect(tester.widget<SwitchListTile>(mute).value, isTrue);
  });

  testWidgets('reloads server values on conflict without announcing success', (
    tester,
  ) async {
    rejection = 409;
    await openSettings(tester);
    await tap(tester, find.byKey(messageKey));
    await tap(tester, find.text('Save changes'));

    expect(requests('GET'), hasLength(2));
    expect(requests('PATCH'), hasLength(1));
    expect(
      find.textContaining('The settings changed on another device'),
      findsOneWidget,
    );
    expect(find.text('Changes saved'), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byKey(messageKey)).value, isTrue);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Enable quiet hours'),
          )
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save changes'),
          )
          .onPressed,
      isNull,
    );
  });
}

import 'dart:async';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../core/realtime/realtime_test_server.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'chat_fixtures.dart';

void main() {
  setUpAll(() async {
    final fonts = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      fonts.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await fonts.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  const groupId = '01890a5d-ac96-774b-bcce-b302099a8061';
  // The golden profile uses device time. Fix the displayed wall time in
  // every runner time zone; the search widget tests cover city time.
  DateTime fixtureTime(int minute) =>
      DateTime(2026, 11, 14, 15, minute).toUtc();

  final reply = messageJson(
    chatId: testChatId,
    sequence: 18,
    createdAt: fixtureTime(18),
    text: 'В пятницу удобно, принесу лампу к 17:00.',
  );
  final personal = chatJson(
    id: testChatId,
    listingTitle: 'Настольная лампа',
    lastMessage: reply,
  );
  final group = chatJson(
    id: groupId,
    kind: 'event',
    listingTitle: 'Подготовка к фестивалю',
    lastMessage: messageJson(
      chatId: groupId,
      sequence: 10,
      createdAt: fixtureTime(10),
      text: '',
      photoIds: ['photo'],
    ),
  );

  Future<ProviderContainer> openChats(
    WidgetTester tester,
    FakeChatApi api, {
    AppLanguage language = AppLanguage.russian,
    ThemeMode themeMode = ThemeMode.light,
    Stream<bool>? network,
  }) async {
    final server = RealtimeTestServer();
    server.adapter.me = {
      ...userJson,
      ...filledProfileJson,
      'city_timezone': null,
    };
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        AppSettings(language: language, themeMode: themeMode),
      ),
      adapter: server.adapter,
      network: network,
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(api),
        realtimeClientProvider.overrideWithValue(FakeCentrifugeClient()),
      ],
    );
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
    return container;
  }

  for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('chats list golden in ${themeMode.name} mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 780);
      addTearDown(tester.view.reset);
      await openChats(
        tester,
        FakeChatApi(chats: [personal, group]),
        themeMode: themeMode,
      );

      expect(find.text('Настольная лампа'), findsOneWidget);
      expect(find.text('Подготовка к фестивалю'), findsOneWidget);
      expect(find.text('Фото'), findsOneWidget);
      await expectLater(
        find.byType(CampusApp),
        matchesGoldenFile('goldens/chats_${themeMode.name}.png'),
      );
    });
  }

  testWidgets('search results golden', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
    await openChats(
      tester,
      FakeChatApi(
        chats: [personal, group],
        searchResults: [
          ChatSearchResult(chat: personal, message: reply, snippet: reply.text),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('chats-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-search-input')), 'лампу');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(CampusApp),
      matchesGoldenFile('goldens/chat_search.png'),
    );
  });

  testWidgets('uses the group fallback title in the list and search', (
    tester,
  ) async {
    final untitled = chatJson(id: groupId, kind: 'purchase', listingTitle: ' ');
    final message = messageJson(chatId: groupId, sequence: 1, text: 'lamp');
    await openChats(
      tester,
      FakeChatApi(
        chats: [untitled],
        searchResults: [
          ChatSearchResult(chat: untitled, message: message, snippet: 'lamp'),
        ],
      ),
      language: AppLanguage.english,
    );

    expect(find.text('Purchase group chat'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chats-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-search-input')), 'lamp');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Purchase group chat'), findsOneWidget);
    expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
    expect(find.text(' '), findsNothing);
  });

  testWidgets('list and search remain usable with large text and keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openChats(
      tester,
      FakeChatApi(
        chats: [personal, group],
        searchResults: [
          ChatSearchResult(chat: personal, message: reply, snippet: reply.text),
        ],
      ),
    );

    await tester.tap(find.byKey(const Key('chats-search')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.enterText(find.byKey(const Key('chat-search-input')), 'лампу');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-search-results')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps cached previews through reconnect until fresh data arrives',
    (tester) async {
      final network = StreamController<bool>();
      addTearDown(network.close);
      final api = FakeChatApi(chats: [personal]);
      await openChats(tester, api, network: network.stream);
      final initialCalls = api.listChatsCalls.length;

      network.add(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chats-offline-cache')), findsOneWidget);
      expect(find.text(reply.text), findsOneWidget);
      expect(api.listChatsCalls, hasLength(initialCalls));

      api.chats.clear();
      final reconnect = Completer<void>();
      api.listChatsGate = reconnect;
      network.add(true);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('chats-reconnecting')), findsOneWidget);
      expect(find.text(reply.text), findsOneWidget);

      reconnect.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chats-reconnecting')), findsNothing);
      expect(find.byKey(const Key('chats-empty')), findsOneWidget);
      expect(find.text(reply.text), findsNothing);
      expect(api.listChatsCalls, hasLength(initialCalls + 1));
    },
  );

  testWidgets('hides a revoked group while the list reloads', (tester) async {
    final api = FakeChatApi(chats: [personal, group]);
    final container = await openChats(tester, api);
    expect(find.text('Подготовка к фестивалю'), findsOneWidget);

    api.chats.remove(group);
    final reload = Completer<void>();
    api.listChatsGate = reload;
    await container.read(chatAccessProvider.notifier).revoke(groupId);
    await tester.pump();

    expect(find.text('Подготовка к фестивалю'), findsNothing);
    expect(find.text(reply.text), findsOneWidget);
    expect(find.byKey(const Key('chats-reconnecting')), findsOneWidget);

    reload.complete();
    await tester.pumpAndSettle();
    expect(find.text('Подготовка к фестивалю'), findsNothing);
    expect(find.byKey(const Key('chats-reconnecting')), findsNothing);
  });
}

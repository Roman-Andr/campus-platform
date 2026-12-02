import 'dart:async';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/domain/chat.dart';
import 'package:campus/src/features/chat/presentation/chat_row.dart';
import 'package:campus/src/features/chat/presentation/chat_screen.dart';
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
  const unknownId = '01890a5d-ac96-774b-bcce-b302099a8062';
  // The golden profile uses device time. Fix the displayed wall time in
  // every runner time zone; the search widget tests cover city time.
  DateTime fixtureTime(int minute) =>
      DateTime(2026, 11, 14, 15, minute).toUtc();

  final reply = messageJson(
    chatId: testChatId,
    sequence: 18,
    senderId: '01890a5d-ac96-774b-bcce-b302099a8059',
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
  final unread = withChatReadState(
    personal,
    const ChatReadOutput(lastReadSequence: 16, unreadCount: 2),
  );
  final read = withChatReadState(
    group,
    const ChatReadOutput(lastReadSequence: 10, unreadCount: 0),
  );
  final unknown = chatJson(
    id: unknownId,
    kind: 'purchase',
    listingTitle: 'Закупка канцтоваров',
    lastMessage: messageJson(
      chatId: unknownId,
      sequence: 5,
      createdAt: fixtureTime(4),
      text: 'Собрали заявки, завтра передам организатору.',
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
        FakeChatApi(chats: [unread, read, unknown]),
        themeMode: themeMode,
      );

      expect(find.text('Настольная лампа'), findsOneWidget);
      expect(find.text('Подготовка к фестивалю'), findsOneWidget);
      expect(find.text('Фото'), findsOneWidget);
      expect(find.text('Закупка канцтоваров'), findsOneWidget);
      expect(find.byKey(const Key('chat-unread-count')), findsOneWidget);
      await expectLater(
        find.byType(CampusApp),
        matchesGoldenFile('goldens/chats_${themeMode.name}.png'),
      );
    });
  }

  for (final (language, unreadLabel, readLabel) in [
    (
      AppLanguage.russian,
      '2 непрочитанных сообщения',
      'Нет непрочитанных сообщений',
    ),
    (AppLanguage.english, '2 unread messages', 'No unread messages'),
  ]) {
    testWidgets('announces confirmed read state in ${language.name}', (
      tester,
    ) async {
      final noHistory = chatJson(
        id: '01890a5d-ac96-774b-bcce-b302099a8063',
        kind: 'event',
        listingTitle: 'Недоступная история',
        readState: const ChatReadOutput(lastReadSequence: 0, unreadCount: 0),
      );
      await openChats(
        tester,
        FakeChatApi(chats: [unread, read, unknown, noHistory]),
        language: language,
      );

      Finder row(String id) => find.byKey(ValueKey('chat-tile-$id'));
      Card card(String id) => tester.widget<Card>(
        find.descendant(of: row(id), matching: find.byType(Card)),
      );
      Finder announcement(String label) =>
          find.bySemanticsLabel(RegExp(RegExp.escape(label)));

      expect(announcement(unreadLabel), findsOneWidget);
      expect(announcement(readLabel), findsOneWidget);
      expect(find.bySemanticsLabel('2'), findsNothing);
      expect(find.byKey(const Key('chat-unread-count')), findsOneWidget);
      expect(card(testChatId).color, isNotNull);
      expect(card(groupId).color, isNull);
      expect(card(unknownId).color, isNull);
      expect(card(noHistory.id).color, isNull);
      expect(tester.widget<ChatRow>(row(unknownId)).data.unreadCount, isNull);
      expect(
        tester.widget<ChatRow>(row(noHistory.id)).data.unreadCount,
        isNull,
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

  for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('opens both chats and searches at 200% in ${themeMode.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 780);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const firstName = 'Александра';
      const lastName = 'Константинопольская';
      final longName = chatJson(
        id: testChatId,
        listingTitle: 'Настольная лампа',
        lastMessage: reply,
        readState: const ChatReadOutput(lastReadSequence: 16, unreadCount: 2),
        participants: [
          personal.participants.first,
          participantJson(
            id: reply.senderId,
            firstName: firstName,
            lastName: lastName,
          ),
        ],
      );
      final container = await openChats(
        tester,
        FakeChatApi(
          chats: [longName, read],
          searchResults: [
            ChatSearchResult(
              chat: longName,
              message: reply,
              snippet: reply.text,
            ),
          ],
        ),
        themeMode: themeMode,
      );

      final router = container.read(appRouterProvider);
      final list = find.byKey(const Key('chats-list'));
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      for (final (id, title, preview, time, label) in [
        (
          testChatId,
          '$firstName $lastName',
          reply.text,
          '15:18',
          '2 непрочитанных сообщения',
        ),
        (
          groupId,
          'Подготовка к фестивалю',
          'Фото',
          '15:10',
          'Нет непрочитанных сообщений',
        ),
      ]) {
        final row = find.byKey(ValueKey('chat-tile-$id'));
        await tester.scrollUntilVisible(row, 100, scrollable: scrollable);
        await tester.pumpAndSettle();
        final viewport = tester.getRect(list);
        for (final text in [title, preview, time]) {
          final bounds = tester.getRect(find.text(text));
          expect(viewport.contains(bounds.topLeft), isTrue, reason: text);
          expect(viewport.contains(bounds.bottomRight), isTrue, reason: text);
        }
        expect(find.bySemanticsLabel(RegExp(label)), findsOneWidget);
        expect(
          find.descendant(
            of: row,
            matching: find.byKey(const Key('chat-unread-count')),
          ),
          id == testChatId ? findsOneWidget : findsNothing,
        );
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).id, id);
        router.pop();
        await tester.pumpAndSettle();
        expect(list, findsOneWidget);
      }

      final search = find.byKey(const Key('chats-search'));
      await tester.scrollUntilVisible(search, -100, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(search);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(320, 640);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.enterText(
        find.byKey(const Key('chat-search-input')),
        'лампу',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat-search-results')), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text(reply.text), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'keeps cached previews through reconnect until fresh data arrives',
    (tester) async {
      final network = StreamController<bool>();
      addTearDown(network.close);
      final api = FakeChatApi(chats: [unread]);
      await openChats(tester, api, network: network.stream);
      final initialCalls = api.listChatsCalls.length;
      const badge = Key('chat-unread-count');

      network.add(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chats-offline-cache')), findsOneWidget);
      expect(find.text(reply.text), findsOneWidget);
      expect(find.byKey(badge), findsOneWidget);
      expect(api.listChatsCalls, hasLength(initialCalls));

      api.chats.clear();
      final reconnect = Completer<void>();
      api.listChatsGate = reconnect;
      network.add(true);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('chats-reconnecting')), findsOneWidget);
      expect(find.text(reply.text), findsOneWidget);
      expect(find.byKey(badge), findsOneWidget);

      reconnect.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chats-reconnecting')), findsNothing);
      expect(find.byKey(const Key('chats-empty')), findsOneWidget);
      expect(find.text(reply.text), findsNothing);
      expect(find.byKey(badge), findsNothing);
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

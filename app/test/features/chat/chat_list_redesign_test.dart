import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/application/chat_document_draft.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/data/chat_photo_uploader.dart';
import 'package:campus/src/features/chat/domain/chat.dart';
import 'package:campus/src/features/chat/presentation/chat_row.dart';
import 'package:campus/src/features/chat/presentation/chat_screen.dart';
import 'package:campus/src/features/chat/presentation/conversation_view.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../core/realtime/realtime_test_server.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/golden_fonts.dart';
import '../../helpers/test_app.dart';
import 'chat_fixtures.dart';

void main() {
  setUpAll(loadGoldenFonts);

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
  const firstName = 'Александра';
  const lastName = 'Константинопольская';
  final longName = chatJson(
    id: testChatId,
    listingTitle: 'Настольная лампа',
    lastMessage: reply,
    readState: unread.readState,
    participants: [
      personal.participants.first,
      participantJson(
        id: reply.senderId,
        firstName: firstName,
        lastName: lastName,
      ),
    ],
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
    List<Override> overrides = const [],
    FakeCentrifugeClient? realtime,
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
        realtimeClientProvider.overrideWithValue(
          realtime ?? FakeCentrifugeClient(),
        ),
        ...overrides,
      ],
    );
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
    return container;
  }

  for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
    for (final (width, scale, suffix) in [
      (390.0, 1.0, ''),
      (320.0, 2.0, '_large_text'),
    ]) {
      testWidgets(
        'chats list golden in ${themeMode.name}, ${width.toInt()} dp',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 780);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await openChats(
            tester,
            FakeChatApi(chats: [unread, read, unknown]),
            themeMode: themeMode,
          );

          final title = find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Чаты'),
          );
          final toolbar = tester.getRect(find.byType(AppBar));
          final toolbarTitleBounds = tester.getRect(title);
          expect(toolbarTitleBounds.top, greaterThanOrEqualTo(toolbar.top));
          expect(toolbarTitleBounds.bottom, lessThanOrEqualTo(toolbar.bottom));
          expect(find.text('Настольная лампа').hitTestable(), findsOneWidget);
          final eventTitle = find.text('Подготовка к фестивалю');
          expect(eventTitle.hitTestable(), findsOneWidget);
          final timestamp = find.text('15:10');
          final titleBounds = tester.getRect(eventTitle);
          final timeBounds = tester.getRect(timestamp);
          if (scale == 2) {
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: eventTitle, matching: find.byType(RichText)),
            );
            final word = paragraph.getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 10),
            );
            expect(word, hasLength(1), reason: 'Keep «Подготовка» on one line');
            expect(timeBounds.top, greaterThanOrEqualTo(titleBounds.bottom));
            expect(timeBounds.width, titleBounds.width);
          } else {
            expect(timeBounds.left, greaterThan(titleBounds.right));
          }
          expect(find.text('Фото'), findsOneWidget);
          expect(find.byIcon(Icons.event_outlined), findsOneWidget);
          expect(find.byKey(const Key('chat-unread-count')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byType(CampusApp),
            matchesGoldenFile('goldens/chats_${themeMode.name}$suffix.png'),
          );
          final purchase = find.byKey(const ValueKey('chat-tile-$unknownId'));
          await tester.scrollUntilVisible(
            purchase,
            100,
            scrollable: find.descendant(
              of: find.byKey(const Key('chats-list')),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('Закупка канцтоваров').hitTestable(),
            findsOneWidget,
          );
          expect(find.byIcon(Icons.shopping_bag_outlined), findsOneWidget);
        },
      );
    }
  }

  for (final (
        language,
        unreadLabel,
        readLabel,
        eventLabel,
        purchaseLabel,
        contextLabel,
      )
      in [
        (
          AppLanguage.russian,
          '2 непрочитанных сообщения',
          'Нет непрочитанных сообщений',
          'Чат мероприятия',
          'Чат закупки',
          'Связанное объявление',
        ),
        (
          AppLanguage.english,
          '2 unread messages',
          'No unread messages',
          'Event group chat',
          'Purchase group chat',
          'Linked listing',
        ),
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
      expect(
        announcement('$eventLabel, Подготовка к фестивалю'),
        findsOneWidget,
      );
      expect(
        announcement('$purchaseLabel, Закупка канцтоваров'),
        findsOneWidget,
      );
      expect(announcement('$contextLabel: Настольная лампа'), findsOneWidget);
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
    final container = await openChats(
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

    expect(container.read(realtimeServiceProvider).isDegraded, isFalse);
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
    expect(find.byIcon(Icons.shopping_bag_outlined), findsOneWidget);
    expect(find.text(' '), findsNothing);
  });

  for (final (themeMode, language) in [
    for (final mode in [ThemeMode.light, ThemeMode.dark])
      for (final language in [AppLanguage.russian, AppLanguage.english])
        (mode, language),
  ]) {
    testWidgets(
      'opens both chats and searches at 200% in ${themeMode.name}, ${language.name}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 780);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
          language: language,
        );

        final router = container.read(appRouterProvider);
        final list = find.byKey(const Key('chats-list'));
        final l10n = tester.element(list).l10n;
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
            l10n.chatsUnreadCount(2),
          ),
          (
            groupId,
            'Подготовка к фестивалю',
            l10n.chatsPhotoPreview,
            '15:10',
            l10n.chatsNoUnreadMessages,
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
          final titleBounds = tester.getRect(find.text(title));
          final timeBounds = tester.getRect(find.text(time));
          expect(timeBounds.top, greaterThanOrEqualTo(titleBounds.bottom));
          expect(timeBounds.width, titleBounds.width);
          expect(
            find.bySemanticsLabel(
              RegExp(
                '${RegExp.escape(title)}.*${RegExp.escape(time)}',
                dotAll: true,
              ),
            ),
            findsOneWidget,
          );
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
        final searchAction = find.semantics.byLabel(l10n.chatSearchTitle);
        expect(searchAction, findsOne);
        tester.semantics.tap(searchAction);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        tester.view.physicalSize = const Size(320, 640);
        tester.view.viewInsets = const FakeViewPadding(bottom: 250);
        await tester.enterText(
          find.byKey(const Key('chat-search-input')),
          'лампу',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chat-search-results')), findsOneWidget);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(find.text(reply.text), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('shared media leaves the organiser title room at 200%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    var opened = 0;
    const title = 'Workshop';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          appBar: ConversationHeader(
            leading: const BackButton(),
            title: title,
            subtitle: 'Event',
            height: 112,
            group: true,
            onMembers: () {},
            onNotifications: () {},
            onSharedContent: () => opened++,
            summarySettings: IconButton(
              tooltip: 'Summary settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    final shared = find.byKey(const Key('chat-shared-open'));
    expect(tester.getSize(find.text(title)).width, greaterThanOrEqualTo(48));
    expect(find.byType(CircleAvatar), findsNothing);
    expect(
      find.byKey(const Key('chat-group-members')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byTooltip('Summary settings').hitTestable(), findsOneWidget);
    expect(shared.hitTestable(), findsOneWidget);
    await tester.tap(shared);
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  for (final (id, kind, theme) in [
    (testChatId, 'personal', ThemeMode.dark),
    (groupId, 'group', ThemeMode.light),
  ]) {
    testWidgets('$kind conversation on mobile', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.reset);
      final isGroup = id == groupId;
      final lines = isGroup
          ? [
              'Напоминаю, встречаемся завтра в 18:00.',
              'Нужно что-то принести с собой?',
              'Только ноутбук. Материалы будут на месте.',
              'Отлично, до встречи!',
            ]
          : [
              'Привет! Лампа ещё актуальна?',
              'Привет! Да, удобно завтра?',
              'Давай в 17:00 в холле корпуса.',
              'Да, подойдёт. Возьму с собой сумку.',
              'Буду к 17:00, напишу, когда подойду.',
            ];
      final history = [
        for (final (index, line) in lines.indexed)
          messageJson(
            chatId: id,
            sequence: index + 1,
            senderId: index.isEven
                ? reply.senderId
                : personal.participants.first.id,
            createdAt: fixtureTime(index + 10),
            text: line,
          ),
      ];
      final chat = chatJson(
        id: id,
        kind: isGroup ? 'event' : 'personal',
        listingTitle: isGroup ? 'Воркшоп по UI/UX' : 'Настольная лампа',
        participants: [
          personal.participants.first,
          participantJson(id: reply.senderId, firstName: 'Саша'),
        ],
        lastMessage: history.last,
      );
      final realtime = FakeCentrifugeClient();
      await openChats(
        tester,
        FakeChatApi(chats: [chat], messages: {id: history}),
        themeMode: theme,
        realtime: realtime,
      );
      await tester.tap(find.byKey(ValueKey('chat-tile-$id')));
      await tester.pumpAndSettle();
      await realtime.retryConnect();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat-messages')), findsOneWidget);
      await expectLater(
        find.byType(CampusApp),
        matchesGoldenFile('goldens/chat_mobile_$kind.png'),
      );
    });
  }

  for (final (id, kind, theme) in [
    (testChatId, 'personal', ThemeMode.dark),
    (groupId, 'group', ThemeMode.light),
  ]) {
    testWidgets('$kind dialog stays usable at 320 × 640 and 200%', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final earlier = messageJson(
        chatId: id,
        sequence: 1,
        senderId: reply.senderId,
        createdAt: fixtureTime(4),
        text: 'Встретимся в холле.',
      );
      final latest = id == testChatId
          ? reply
          : messageJson(
              chatId: groupId,
              sequence: 10,
              senderId: reply.senderId,
              createdAt: fixtureTime(10),
              text: 'Встречаемся в пятницу.',
            );
      final api = FakeChatApi(
        chats: [longName, read],
        messages: {
          id: [earlier, latest],
        },
      );
      const documentName = 'agenda.txt';
      var documentPicks = 0;
      final uploader = FakeChatPhotoUploader();
      final picker = FakePhotoPicker(
        galleryFiles: [testImage('one.png'), testImage('two.png')],
      );
      final container = await openChats(
        tester,
        api,
        themeMode: theme,
        overrides: [
          chatPhotoUploaderProvider.overrideWithValue(uploader),
          chatDocumentPickerProvider.overrideWithValue((_) async {
            documentPicks++;
            return XFile.fromData(
              Uint8List.fromList([65, 66, 67]),
              name: documentName,
              path: documentName,
            );
          }),
          photoPickerProvider.overrideWithValue(picker),
          photoConfigProvider.overrideWithValue(
            const PhotoConfig(
              maxBytes: 1024 * 1024,
              listingLimit: 10,
              pollInterval: Duration.zero,
              processingTimeout: Duration(seconds: 1),
            ),
          ),
        ],
      );
      final row = find.byKey(ValueKey('chat-tile-$id'));
      await tester.scrollUntilVisible(
        row,
        100,
        scrollable: find.descendant(
          of: find.byKey(const Key('chats-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(row);
      await tester.pumpAndSettle();

      final screen = find.byType(ChatScreen);
      final l10n = tester.element(screen).l10n;
      final messages = find.byKey(const Key('chat-messages'));
      final input = find.byKey(const Key('chat-input'));
      final send = find.byKey(const Key('chat-send'));
      final attach = find.byKey(const Key('chat-attach'));
      final overflow = find.byKey(const Key('chat-header-overflow'));
      final shared = find.byKey(const Key('chat-shared-open'));
      final pins = find.byKey(const Key('chat-pins-open'));
      final notices = find.byKey(const Key('chat-notifications'));
      final inputHint = id == testChatId
          ? l10n.chatInputHint
          : l10n.chatGroupInputHint;

      void expectUsable(double visibleBottom) {
        expect(tester.takeException(), isNull);
        for (final control in [messages, input, send, attach, overflow]) {
          expect(control.hitTestable(), findsOneWidget);
          expect(
            tester.getBottomLeft(control).dy,
            lessThanOrEqualTo(visibleBottom),
          );
        }
        expect(tester.getSize(messages).height, greaterThanOrEqualTo(48));
        expect(find.byTooltip(l10n.chatSend), findsOneWidget);
        expect(
          find.byTooltip(l10n.chatAttachmentAdd).hitTestable(),
          findsOneWidget,
        );
        final attachmentNodes = <SemanticsData>[];
        bool visitAttachment(SemanticsNode node) {
          attachmentNodes.add(node.getSemanticsData());
          node.visitChildren(visitAttachment);
          return true;
        }

        visitAttachment(tester.getSemantics(attach));
        expect(
          attachmentNodes.map((node) => node.tooltip),
          contains(l10n.chatAttachmentAdd),
        );
        expect(
          attachmentNodes.any((node) => node.hasAction(SemanticsAction.tap)),
          isTrue,
        );
      }

      expectUsable(640);
      expect(tester.widget<ChatScreen>(screen).id, id);
      expect(find.byKey(const Key('shell-chats')), findsNothing);
      expect(find.bySemanticsLabel(RegExp(inputHint)), findsAtLeastNWidgets(1));
      Future<void> openHeaderActions() async {
        expect(
          tester.widget<PopupMenuButton<VoidCallback>>(overflow).tooltip,
          l10n.moreActions,
        );
        expect(tester.getSize(overflow).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(overflow);
        await tester.pumpAndSettle();
        for (final (control, label) in [
          (notices, l10n.notificationSettingsChatTitle),
          (shared, l10n.chatSharedTitle),
          (pins, l10n.chatPinsTitle),
        ]) {
          expect(control.hitTestable(), findsOneWidget);
          expect(
            find.descendant(of: control, matching: find.text(label)),
            findsOneWidget,
          );
        }
      }

      await openHeaderActions();
      if (id == testChatId) {
        Navigator.of(tester.element(overflow)).pop();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('chat-menu')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.text(l10n.chatListingContext).hitTestable(),
          findsOneWidget,
        );
        await expectLater(
          find.byType(CampusApp),
          matchesGoldenFile('goldens/chat_compact_personal.png'),
        );
      } else {
        final members = find.byKey(const Key('chat-group-members'));
        expect(members.hitTestable(), findsOneWidget);
        await tester.tap(members);
        await tester.pumpAndSettle();
        expect(find.text(l10n.chatGroupMembers), findsOneWidget);
        container.read(appRouterProvider).pop();
        await tester.pumpAndSettle();
      }

      final draft = List.filled(8, 'Многострочный черновик.').join('\n');
      await tester.enterText(input, draft);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expectUsable(390);
      expect(
        find.byTooltip(l10n.chatOpenContext).hitTestable(),
        findsOneWidget,
      );

      final viewport = tester.getRect(messages);
      final historyPosition = tester
          .widget<ListView>(messages)
          .controller!
          .position;
      final latestOffset = historyPosition.pixels;
      await tester.dragFrom(
        Offset(viewport.right - 5, viewport.center.dy),
        const Offset(0, 500),
      );
      await tester.pumpAndSettle();
      expect(historyPosition.pixels, lessThan(latestOffset));
      final olderText = find.text(earlier.text);
      await tester.ensureVisible(olderText);
      await tester.pumpAndSettle();
      expect(olderText.hitTestable(), findsOneWidget);

      await tester.tap(attach);
      await tester.pumpAndSettle();
      final document = find.byKey(const Key('chat-attach-document'));
      await tester.ensureVisible(document);
      expect(document.hitTestable(), findsOneWidget);
      expect(find.text(l10n.chatDocumentChoose).hitTestable(), findsOneWidget);
      await tester.tap(document);
      await tester.pumpAndSettle();
      expect(documentPicks, 1);
      expect(find.text(documentName).hitTestable(), findsOneWidget);
      expect(api.sendCalls, isEmpty);
      expect(uploader.calls, isEmpty);
      expectUsable(390);
      final removeDocument = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == l10n.chatDocumentRemove,
      );
      // The attachment area can scroll independently above a tall keyboard.
      await tester.ensureVisible(removeDocument);
      await tester.pumpAndSettle();
      expect(removeDocument.hitTestable(), findsOneWidget);
      await tester.tap(removeDocument);
      await tester.pumpAndSettle();
      expect(find.text(documentName), findsNothing);
      expect(tester.widget<TextField>(input).controller!.text, draft);

      await tester.tap(attach);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-attach-camera')), findsOneWidget);
      final gallery = find.byKey(const Key('chat-attach-gallery'));
      expect(gallery.hitTestable(), findsOneWidget);
      expect(find.text(l10n.photoChoose).hitTestable(), findsOneWidget);
      await tester.tap(gallery);
      await tester.pumpAndSettle();
      expect(uploader.calls, hasLength(2));
      expectUsable(390);

      final strip = find.byKey(const Key('chat-photo-strip'));
      final remove = find.byKey(const Key('chat-photo-remove-0'));
      expect(strip, findsOneWidget);
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      expect(remove.hitTestable(), findsOneWidget);
      await tester.tap(remove);
      await tester.pumpAndSettle();

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expectUsable(640);
      expect(tester.widget<TextField>(input).controller!.text, draft);
      expect(strip, findsOneWidget);
      await tester.tap(input);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      expectUsable(390);

      if (id == groupId) {
        await expectLater(
          find.byType(CampusApp),
          matchesGoldenFile('goldens/chat_compact_group_keyboard.png'),
        );
      }

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(api.sendCalls.single.chatId, id);
      expect(api.sendCalls.single.text, draft);
      expect(api.sendCalls.single.photoIds, ['upload-2']);
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      expect(strip, findsNothing);
      expectUsable(390);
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

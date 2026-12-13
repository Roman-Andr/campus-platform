import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_image.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/realtime/realtime_failure.dart';
import 'package:campus/src/core/realtime/realtime_models.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/application/chat_config.dart';
import 'package:campus/src/features/chat/application/chat_document_draft.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/application/chat_reaction_overlay.dart';
import 'package:campus/src/features/chat/application/chat_shared_pager.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/data/chat_document_transport.dart';
import 'package:campus/src/features/chat/data/chat_photo_uploader.dart';
import 'package:campus/src/features/chat/data/chat_reactions_api.dart';
import 'package:campus/src/features/chat/data/chat_shared_api.dart';
import 'package:campus/src/features/chat/data/chat_store.dart';
import 'package:campus/src/features/chat/data/chat_voice_android_player.dart';
import 'package:campus/src/features/chat/data/chat_voice_capture.dart';
import 'package:campus/src/features/chat/data/chat_voice_wire_client.dart';
import 'package:campus/src/features/chat/presentation/chat_message_documents.dart';
import 'package:campus/src/features/chat/presentation/chat_screen.dart';
import 'package:campus/src/features/chat/presentation/chat_shared_dialog.dart';
import 'package:campus/src/features/chat/presentation/chat_voice_composer.dart';
import 'package:campus/src/features/chat/presentation/chat_voice_playback_dialog.dart';
import 'package:campus/src/features/privacy/data/privacy_api.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/fake_centrifuge.dart';
import '../../core/realtime/realtime_test_server.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../complaints/fixtures.dart';
import '../listings/fixtures.dart';
import '../privacy/privacy_fixtures.dart';
import 'chat_fixtures.dart';

class _VoiceCaptureFixture implements ChatVoiceCapture {
  final _events = StreamController<ChatVoiceCaptureSignal>.broadcast();
  final calls = <String>[];
  Completer<bool>? permissionReply;

  @override
  Stream<ChatVoiceCaptureSignal> get events => _events.stream;
  Future<void> dispose() => _events.close();
  @override
  Future<bool> available() async => true;
  @override
  Future<void> activate(String scope) async => calls.add('activate');
  @override
  Future<bool> hasPermission(String scope) async => false;
  @override
  Future<bool> requestPermission(String scope) async {
    calls.add('permission');
    return permissionReply?.future ?? true;
  }

  @override
  Future<int> start(String scope) async {
    calls.add('start');
    return 1;
  }

  @override
  Future<Uint8List> finish(String scope, int id) async {
    calls.add('finish');
    return Uint8List.fromList([0, 0, 1, 0]);
  }

  @override
  Future<void> invalidate(String scope) async => calls.add('invalidate');
}

class _ChatUploadGate extends ChatDocumentTransport {
  _ChatUploadGate(Dio dio) : super(dio, () => null);

  final started = Completer<CancelToken>();
  final reply = Completer<String>();

  @override
  Future<String> upload(
    String chat,
    Object owner,
    ChatDocumentFile file,
    CancelToken cancel,
    void Function(int sent, int total) progress, {
    void Function(String id)? onReserved,
  }) {
    started.complete(cancel);
    return reply.future;
  }
}

class _ChatDownloadGate extends ChatDocumentTransport {
  _ChatDownloadGate(Dio dio) : super(dio, () => null);

  final reply = Completer<Uint8List>();
  final calls = <({String chat, String message, String document})>[];

  @override
  Future<Uint8List> download(
    String chat,
    String message,
    String document,
    Object owner,
    CancelToken cancel, {
    required int size,
    required String mediaType,
  }) {
    calls.add((chat: chat, message: message, document: document));
    return reply.future;
  }
}

XFile _chatFile() => XFile.fromData(
  Uint8List.fromList([65, 66, 67]),
  name: 'agenda.txt',
  path: 'agenda.txt',
);

class _SharedUiApi implements ChatSharedApi {
  final calls = <({ChatSharedKind kind, String query, String? cursor})>[];
  final verified = <ChatSharedItem>[];
  Future<ChatSharedPage> Function(ChatSharedKind kind, String? cursor)? reply;
  bool sourceExists = false;

  @override
  Future<ChatSharedPage> page(
    String chatId,
    ChatSharedKind kind,
    String query,
    String? cursor,
    Object owner,
    CancelToken cancel,
  ) async {
    calls.add((kind: kind, query: query, cursor: cursor));
    return await reply?.call(kind, cursor) ?? const ChatSharedPage(items: []);
  }

  @override
  Future<bool> isSourceVisible(
    ChatSharedItem item,
    Object owner,
    CancelToken cancel,
  ) async {
    verified.add(item);
    return sourceExists;
  }
}

class _ChatReactionsFixture implements ChatReactionsApi {
  final selected = <String, ChatReactionChoice>{};
  final writes = <({String id, ChatReactionChoice? choice, String key})>[];

  @override
  Future<Map<String, ChatReactionSummary>> list(
    String chatId,
    List<String> messageIds,
    Object session,
    CancelToken cancel,
  ) async {
    expect(chatId, testChatId);
    return {
      for (final id in messageIds)
        id: ChatReactionSummary(
          counts: [
            if (selected[id] case final choice?) (choice: choice, count: 1),
          ],
          own: selected[id],
        ),
    };
  }

  @override
  Future<void> set(
    String chatId,
    String messageId,
    ChatReactionChoice? choice,
    String key,
    Object session,
    CancelToken cancel,
  ) async {
    expect(chatId, testChatId);
    writes.add((id: messageId, choice: choice, key: key));
    if (choice == null) {
      selected.remove(messageId);
    } else {
      selected[messageId] = choice;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const otherId = '01890a5d-ac96-774b-bcce-b302099a8059';

  Future<({FakeChatApi api, FakeChatRealtime realtime})> pumpChats(
    WidgetTester tester, {
    FakeChatApi? api,
    FakeChatRealtime? realtime,
    FakeHttpAdapter? server,
    Stream<bool>? network,
    FakePrivacyApi? privacyApi,
    List<Override> extraOverrides = const [],
  }) async {
    final chatApi = api ?? FakeChatApi();
    final chatRealtime = realtime ?? FakeChatRealtime();
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      adapter: server,
      network: network,
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(chatApi),
        chatRealtimeProvider.overrideWithValue(chatRealtime),
        chatConfigProvider.overrideWithValue(
          const ChatConfig(maxMessageLength: 4000, retryDelays: []),
        ),
        if (privacyApi != null)
          privacyApiProvider.overrideWithValue(privacyApi),
        ...extraOverrides,
      ],
    );
    return (api: chatApi, realtime: chatRealtime);
  }

  Future<void> openChats(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
  }

  Future<void> openChat(WidgetTester tester) async {
    await openChats(tester);
    await tester.tap(find.byKey(const ValueKey('chat-tile-$testChatId')));
    await tester.pumpAndSettle();
  }

  testWidgets('shared Links pages manually and never launch an old label', (
    tester,
  ) async {
    const label = 'https://links.invalid/inert';
    final shared = _SharedUiApi()
      ..reply = (kind, cursor) async => switch ((kind, cursor)) {
        (ChatSharedKind.links, null) => const ChatSharedPage(
          items: [],
          nextPage: 'scoped-next',
        ),
        (ChatSharedKind.links, 'scoped-next') => const ChatSharedPage(
          items: [
            ChatSharedItem(
              id: 'old-source',
              chatId: testChatId,
              messageId: 'old-source',
              sequence: 7,
              kind: ChatSharedKind.links,
              linkLabels: [label],
            ),
          ],
        ),
        _ => const ChatSharedPage(items: []),
      };
    await pumpChats(
      tester,
      api: FakeChatApi(chats: [chatJson(id: testChatId)]),
      extraOverrides: [chatSharedApiProvider.overrideWithValue(shared)],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-shared-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Links'));
    await tester.pumpAndSettle();
    expect(
      shared.calls.where((item) => item.kind == ChatSharedKind.links),
      hasLength(1),
    );
    expect(find.text(label), findsNothing);
    await tester.tap(find.byKey(const Key('chat-shared-more')));
    await tester.pumpAndSettle();
    expect(shared.calls.last.cursor, 'scoped-next');
    expect(find.text(label), findsOneWidget);
    expect(shared.verified, isEmpty);
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(shared.verified.single.messageId, 'old-source');
    expect(find.byType(ChatSharedDialog), findsOneWidget);
    expect(find.text(label), findsNothing);
  });

  testWidgets('shared search and More scroll above a short IME at 200%', (
    tester,
  ) async {
    const label = 'https://links.invalid/inert';
    final shared = _SharedUiApi()
      ..reply = (kind, cursor) async => switch ((kind, cursor)) {
        (ChatSharedKind.links, null) => const ChatSharedPage(
          items: [],
          nextPage: 'compact-next',
        ),
        (ChatSharedKind.links, 'compact-next') => const ChatSharedPage(
          items: [
            ChatSharedItem(
              id: 'compact-source',
              chatId: testChatId,
              messageId: 'compact-source',
              sequence: 7,
              kind: ChatSharedKind.links,
              linkLabels: [label],
            ),
          ],
        ),
        _ => const ChatSharedPage(items: []),
      };
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 380);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpChats(
      tester,
      api: FakeChatApi(chats: [chatJson(id: testChatId)]),
      extraOverrides: [chatSharedApiProvider.overrideWithValue(shared)],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-shared-open')));
    await tester.pumpAndSettle();
    final scroll = find.byKey(const Key('chat-shared-scroll'));
    final scrollable = find.descendant(
      of: scroll,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(scrollable, findsOneWidget);
    final links = find.text('Links');
    await tester.ensureVisible(links);
    await tester.tap(links);
    await tester.pumpAndSettle();
    final query = find.byKey(const Key('chat-shared-query'));
    await tester.scrollUntilVisible(query, 32, scrollable: scrollable);
    await tester.showKeyboard(query);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();
    await tester.enterText(query, 'inert');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(shared.calls.last.query, 'inert');
    expect(shared.calls.last.cursor, isNull);
    expect(tester.takeException(), isNull);

    final more = find.byKey(const Key('chat-shared-more'));
    final callsBeforeMore = shared.calls.length;
    await tester.scrollUntilVisible(more, 32, scrollable: scrollable);
    await tester.pumpAndSettle();
    final moreCenter = tester.getCenter(more);
    expect(tester.getRect(scroll).contains(moreCenter), isTrue);
    expect(moreCenter.dy, lessThan(180)); // 380px window - 200px IME.
    expect(more.hitTestable(), findsOneWidget);
    expect(shared.calls, hasLength(callsBeforeMore));
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(shared.calls.last.cursor, 'compact-next');
    expect(shared.verified, isEmpty);
    final item = find.byKey(const ValueKey('chat-shared-compact-source'));
    await tester.scrollUntilVisible(item, 32, scrollable: scrollable);
    await tester.pumpAndSettle();
    final visibleItem = tester.getRect(item).intersect(tester.getRect(scroll));
    expect(visibleItem.height, greaterThanOrEqualTo(44));
    expect(visibleItem.center.dy, lessThan(180));
    await tester.tapAt(visibleItem.center);
    await tester.pumpAndSettle();
    expect(shared.verified.single.messageId, 'compact-source');
    expect(find.byType(ChatSharedDialog), findsOneWidget);
    expect(find.text(label), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared links clear on stale realtime but can be searched', (
    tester,
  ) async {
    const label = 'https://school.invalid/reference';
    final shared = _SharedUiApi()
      ..reply = (kind, _) async => ChatSharedPage(
        items: [
          if (kind == ChatSharedKind.links)
            const ChatSharedItem(
              id: 'linked-message',
              chatId: testChatId,
              messageId: 'linked-message',
              sequence: 7,
              kind: ChatSharedKind.links,
              linkLabels: [label],
            ),
        ],
      );
    final realtime = FakeChatRealtime();
    await pumpChats(
      tester,
      api: FakeChatApi(chats: [chatJson(id: testChatId)]),
      realtime: realtime,
      extraOverrides: [chatSharedApiProvider.overrideWithValue(shared)],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-shared-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Links'));
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget);
    final calls = shared.calls.length;

    final subscription = realtime.subscription!;
    subscription.emitStatus(
      RealtimeChannelStatus(
        channel: subscription.channel,
        phase: RealtimeSubscriptionPhase.subscribed,
        stale: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
    expect(shared.calls.length, calls);
    await tester.tap(find.byKey(const Key('chat-shared-refresh')));
    await tester.pumpAndSettle();
    expect(shared.calls.length, calls + 1);
    expect(find.text(label), findsOneWidget);
  });

  testWidgets('shared Files reopen only the verified original message', (
    tester,
  ) async {
    const document = ChatDocumentOutput(
      id: 'attachment',
      name: 'agenda.pdf',
      mediaType: 'application/pdf',
      sizeBytes: 12,
    );
    final row = MessageOutput.fromJson({
      ...messageJson(
        chatId: testChatId,
        sequence: 7,
        senderId: otherId,
      ).toJson(),
      'documents': [document.toJson()],
    });
    final shared = _SharedUiApi()
      ..sourceExists = true
      ..reply = (kind, _) async => ChatSharedPage(
        items: [
          if (kind == ChatSharedKind.files)
            ChatSharedItem(
              id: row.id,
              chatId: testChatId,
              messageId: row.id,
              sequence: 7,
              kind: kind,
              documents: const [document],
            ),
        ],
      );
    await pumpChats(
      tester,
      api: FakeChatApi(
        chats: [chatJson(id: testChatId)],
        messages: {
          testChatId: [row],
        },
      ),
      extraOverrides: [chatSharedApiProvider.overrideWithValue(shared)],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-shared-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    final file = find.descendant(
      of: find.byType(ChatSharedDialog),
      matching: find.text('agenda.pdf'),
    );
    expect(file, findsOneWidget);
    expect(shared.verified, isEmpty);
    await tester.tap(file);
    await tester.pumpAndSettle();
    expect(shared.verified.single.messageId, row.id);
    expect(find.byType(ChatSharedDialog), findsNothing);
    expect(
      tester.widget<ChatScreen>(find.byType(ChatScreen)).initialSequence,
      7,
    );
  });

  testWidgets(
    'shared metadata is dropped when membership is revoked mid-read',
    (tester) async {
      final late = Completer<ChatSharedPage>();
      final shared = _SharedUiApi()..reply = (_, _) => late.future;
      await pumpChats(
        tester,
        api: FakeChatApi(chats: [chatJson(id: testChatId)]),
        extraOverrides: [chatSharedApiProvider.overrideWithValue(shared)],
      );
      await openChat(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('chat-input'))),
        listen: false,
      );
      await tester.tap(find.byKey(const Key('chat-shared-open')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(shared.calls, hasLength(1));
      unawaited(container.read(chatAccessProvider.notifier).revoke(testChatId));
      await tester.pumpAndSettle();
      late.complete(
        const ChatSharedPage(
          items: [
            ChatSharedItem(
              id: 'late-photo',
              chatId: testChatId,
              messageId: 'late-photo',
              sequence: 8,
              kind: ChatSharedKind.media,
              photoIds: ['late-asset'],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('chat-shared-late-photo')),
        findsNothing,
      );
      expect(shared.verified, isEmpty);
    },
  );

  FakeChatApi unreadApi() {
    final message = messageJson(
      chatId: testChatId,
      sequence: 1,
      senderId: otherId,
    );
    return FakeChatApi(
      chats: [
        chatJson(
          id: testChatId,
          lastMessage: message,
          readState: const ChatReadOutput(lastReadSequence: 0, unreadCount: 1),
        ),
      ],
      messages: {
        testChatId: [message],
      },
    );
  }

  testWidgets(
    'sets, replaces, and removes a reaction without editing a message',
    (tester) async {
      final message = messageJson(
        chatId: testChatId,
        sequence: 1,
        text: 'React here',
      );
      final chatApi = FakeChatApi(
        chats: [chatJson(id: testChatId, lastMessage: message)],
        messages: {
          testChatId: [message],
        },
      );
      final reactions = _ChatReactionsFixture();
      await pumpChats(
        tester,
        api: chatApi,
        extraOverrides: [chatReactionsApiProvider.overrideWithValue(reactions)],
      );
      await openChat(tester);
      Future<void> pick(ChatReactionChoice choice) async {
        await tester.tap(
          find.byKey(ValueKey('chat-message-menu-${message.clientId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('chat-action-react')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('chat-react-${choice.name}')));
        await tester.pumpAndSettle();
      }

      final like = find.byKey(ValueKey('chat-reaction-${message.id}-like'));
      final love = find.byKey(ValueKey('chat-reaction-${message.id}-love'));
      await pick(ChatReactionChoice.like);
      expect(like, findsOneWidget);
      expect(tester.widget<FilterChip>(like).selected, isTrue);
      await pick(ChatReactionChoice.love);
      expect(like, findsNothing);
      expect(love, findsOneWidget);
      await tester.tap(love);
      await tester.pumpAndSettle();
      expect(love, findsNothing);
      expect(reactions.writes.map((w) => w.id), everyElement(message.id));
      expect(reactions.writes.map((w) => w.choice), [
        ChatReactionChoice.like,
        ChatReactionChoice.love,
        null,
      ]);
      expect(reactions.writes.map((w) => w.key).toSet(), hasLength(3));
      expect(find.text('React here'), findsOneWidget);
      expect(chatApi.editCalls, isEmpty);
      expect(chatApi.sendCalls, isEmpty);
    },
  );

  const unreadBadge = Key('chat-unread-count');

  testWidgets('shows accessible personal receipts from the dialog snapshot', (
    tester,
  ) async {
    final messages = [
      messageJson(chatId: testChatId, sequence: 1),
      messageJson(chatId: testChatId, sequence: 2, senderId: otherId),
      messageJson(chatId: testChatId, sequence: 3),
    ];
    ChatOutput snapshot([int? peerReadThrough]) => chatJson(
      id: testChatId,
      lastMessage: messages.last,
      readState: const ChatReadOutput(lastReadSequence: 3, unreadCount: 0),
      peerReadThroughSequence: peerReadThrough,
    );
    final api = FakeChatApi(
      chats: [snapshot()],
      messages: {testChatId: messages},
    );
    final socket = FakeCentrifugeClient();
    final network = StreamController<bool>();
    addTearDown(network.close);
    await pumpChats(
      tester,
      api: api,
      network: network.stream,
      server: RealtimeTestServer().adapter,
      extraOverrides: [realtimeClientProvider.overrideWithValue(socket)],
    );
    await openChat(tester);
    final receipt = find.bySemanticsLabel(RegExp('Read by recipient'));
    expect(receipt, findsNothing);
    expect(find.text('Read by you'), findsOneWidget);

    final personal =
        socket.getSubscription('user#${userJson['id']}')! as FakeSubscription;
    void wake(int offset) => personal.addPublication(
      offset: offset,
      data: {
        'type': 'chat.peer_read',
        'chat_id': testChatId,
        'peer_read_through_sequence': 3,
      },
    );
    wake(1);
    await tester.pumpAndSettle();
    expect(receipt, findsNothing);

    api.chats[0] = snapshot(2);
    wake(2);
    await tester.pumpAndSettle();
    expect(find.text('Read by recipient'), findsOneWidget);
    expect(receipt, findsOneWidget);
    expect(
      find.byKey(ValueKey('chat-read-${messages.first.clientId}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('chat-read-${messages.last.clientId}')),
      findsNothing,
    );

    network.add(false);
    await tester.pumpAndSettle();
    expect(receipt, findsOneWidget);
    api.chats[0] = snapshot();
    network.add(true);
    await tester.pumpAndSettle();
    expect(receipt, findsOneWidget);

    network.add(false);
    await tester.pumpAndSettle();
    api.chats[0] = snapshot(3);
    network.add(true);
    await tester.pumpAndSettle();
    expect(receipt, findsNWidgets(2));
  });

  for (final kind in ['event', 'purchase']) {
    testWidgets('suppresses peer receipts in a $kind group', (tester) async {
      final chat = chatJson(
        id: testChatId,
        kind: kind,
        readState: const ChatReadOutput(lastReadSequence: 2, unreadCount: 0),
        peerReadThroughSequence: 2,
      );
      final api = FakeChatApi(
        chats: [chat],
        messages: {
          testChatId: [
            messageJson(chatId: testChatId, sequence: 1),
            messageJson(chatId: testChatId, sequence: 2, senderId: otherId),
          ],
        },
      );
      await pumpChats(tester, api: api);
      await openChat(tester);
      expect(find.text('Read by recipient'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Read by recipient')), findsNothing);
      expect(find.text('Read by you'), findsOneWidget);
    });
  }

  testWidgets('marks the visible latest message and clears the unread badge', (
    tester,
  ) async {
    final api = unreadApi();
    await pumpChats(tester, api: api);
    await openChats(tester);
    expect(find.byKey(unreadBadge), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chat-tile-$testChatId')));
    await tester.pumpAndSettle();
    expect(api.readCalls.single.throughId, 'server-1');
    expect(find.text('Read by you'), findsOneWidget);

    final context = tester.element(find.byKey(const Key('chat-input')));
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appRouterProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(unreadBadge), findsNothing);
  });

  testWidgets(
    'reloads another device read and reconciles on socket reconnect',
    (tester) async {
      final api = unreadApi();
      final realtime = FakeCentrifugeClient();
      final server = RealtimeTestServer();
      await pumpChats(
        tester,
        api: api,
        server: server.adapter,
        extraOverrides: [realtimeClientProvider.overrideWithValue(realtime)],
      );
      await openChats(tester);
      expect(find.byKey(unreadBadge), findsOneWidget);

      await api.markRead(
        testChatId,
        throughId: 'server-1',
        idempotencyKey: 'device-2',
      );
      final personal =
          realtime.getSubscription('user#${userJson['id']}')!
              as FakeSubscription;
      personal.addPublication(
        offset: 1,
        data: {
          'chat_id': testChatId,
          'last_read_sequence': 1,
          'unread_count': 0,
        },
      );
      await tester.pumpAndSettle();
      expect(find.byKey(unreadBadge), findsNothing);

      realtime.dropConnection();
      await tester.pump();
      api.chats[0] = chatJson(
        id: testChatId,
        lastMessage: messageJson(
          chatId: testChatId,
          sequence: 3,
          senderId: otherId,
        ),
        readState: const ChatReadOutput(lastReadSequence: 1, unreadCount: 2),
      );
      await realtime.reconnect();
      await tester.pumpAndSettle();
      expect(find.byKey(unreadBadge), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    },
  );

  testWidgets('retries a read with the same key after network recovery', (
    tester,
  ) async {
    final api = unreadApi()..markReadError = const NetworkFailure();
    final network = StreamController<bool>();
    addTearDown(network.close);
    await pumpChats(tester, api: api, network: network.stream);
    await openChat(tester);
    expect(find.byKey(const Key('chat-read-error')), findsOneWidget);
    final failed = api.readCalls.single;

    network.add(false);
    await tester.pumpAndSettle();
    network.add(true);
    await tester.pumpAndSettle();

    expect(api.readCalls, [failed, failed]);
    expect(find.byKey(const Key('chat-read-error')), findsNothing);
  });

  testWidgets('an expired typing response keeps a bounded heartbeat', (
    tester,
  ) async {
    final api = unreadApi()..typingExpiry = DateTime.utc(2000);
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.enterText(find.byKey(const Key('chat-input')), 'draft');
    await tester.pump(const Duration(seconds: 1));
    expect(api.heartbeatCalls.where((call) => call.typing), hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(api.heartbeatCalls.where((call) => call.typing), hasLength(2));
  });

  testWidgets(
    'a typing disconnect and leaving clear presence without background reads',
    (tester) async {
      final api = unreadApi();
      final (:realtime, api: _) = await pumpChats(tester, api: api);
      await openChat(tester);
      final subscription = realtime.subscription!;
      api.presence = [
        const PresenceItemOutput(userId: otherId, typing: true, open: true),
      ];
      realtime.emit(
        data: {'chat_id': testChatId, 'typing': true, 'open': true},
      );
      await tester.pumpAndSettle();
      expect(find.text('Typing…'), findsOneWidget);

      subscription.emitStatus(
        RealtimeChannelStatus(
          channel: subscription.channel,
          phase: RealtimeSubscriptionPhase.subscribing,
          stale: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Typing…'), findsNothing);

      api.presence = [];
      subscription.emitStatus(subscription.currentStatus);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('chat-input')), 'draft');
      await tester.pumpAndSettle();
      expect(api.heartbeatCalls.last.typing, isTrue);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      final beats = api.heartbeatCalls.length;
      expect(api.presenceCloses, [testChatId]);
      api.messages[testChatId]!.add(
        messageJson(chatId: testChatId, senderId: otherId, sequence: 2),
      );
      realtime.emit(
        offset: 2,
        data: {
          'chat_id': testChatId,
          'action': 'created',
          'message_id': 'server-2',
          'sequence': 2,
          'version': 1,
        },
      );
      await tester.pump(const Duration(seconds: 20));
      expect(api.heartbeatCalls, hasLength(beats));
      expect(api.readCalls.map((call) => call.throughId), ['server-1']);

      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(api.readCalls.map((call) => call.throughId), [
        'server-1',
        'server-2',
      ]);

      final context = tester.element(find.byKey(const Key('chat-input')));
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(appRouterProvider).pop();
      await tester.pumpAndSettle();
      final closedBeats = api.heartbeatCalls.length;
      await tester.pump(const Duration(seconds: 20));
      expect(api.heartbeatCalls, hasLength(closedBeats));
      expect(api.presenceCloses, [testChatId, testChatId]);
    },
  );

  testWidgets('lists dialogs and shows history in server order', (
    tester,
  ) async {
    final server = FakeHttpAdapter();
    final api = FakeChatApi(
      chats: [
        chatJson(
          id: testChatId,
          lastMessage: messageJson(
            chatId: testChatId,
            sequence: 3,
            text: 'Latest',
          ),
        ),
      ],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 3, text: 'Third'),
          messageJson(chatId: testChatId, sequence: 1, text: 'First'),
          messageJson(chatId: testChatId, sequence: 2, text: 'Second'),
        ],
      },
    );
    await pumpChats(tester, api: api, server: server);
    await openChats(tester);

    expect(find.byKey(const ValueKey('chat-tile-$testChatId')), findsOneWidget);
    expect(find.text('Мария Петрова'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chat-tile-$testChatId')));
    await tester.pumpAndSettle();
    final texts = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((text) => text.data)
        .toList();
    expect(texts, ['First', 'Second', 'Third']);
  });

  const groupDenied = ProblemFailure(
    Problem(
      type: 'urn:problem:campus:chat_not_found',
      title: 'Chat not found',
      status: 404,
      code: ProblemCode.chatNotFound,
    ),
  );

  FakeChatApi groupApi({String kind = 'event'}) => FakeChatApi(
    chats: [
      chatJson(id: testChatId, kind: kind, listingTitle: 'Campus concert'),
    ],
    messages: {
      testChatId: [
        messageJson(
          chatId: testChatId,
          sequence: 1,
          text: 'Meet in the hall',
          senderId: otherId,
        ),
      ],
    },
  );

  testWidgets('a group uses the listing title and loads its active members', (
    tester,
  ) async {
    final api = groupApi()
      ..membersError = const NetworkFailure()
      ..members.add(
        MemberOutput(
          id: otherId,
          firstName: 'Maria',
          lastName: 'Petrova',
          accountType: 'student',
          joinedAt: DateTime.utc(2026, 11, 14),
          isOrganizer: true,
        ),
      );
    await pumpChats(tester, api: api);
    await openChat(tester);

    expect(find.widgetWithText(AppBar, 'Campus concert'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Campus concert'), findsOneWidget);
    expect(find.text('Meet in the hall'), findsOneWidget);
    expect(find.text('Мария Петрова'), findsOneWidget);
    expect(find.byTooltip('Chat notifications'), findsOneWidget);
    expect(find.byKey(const Key('chat-menu')), findsNothing);

    await tester.tap(find.byKey(const Key('chat-group-members')));
    await tester.pumpAndSettle();
    expect(find.text('Members'), findsOneWidget);
    expect(find.text('Organizer'), findsNothing);
    api.membersError = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Maria Petrova'), findsOneWidget);
    expect(find.text('Organizer'), findsOneWidget);
  });

  testWidgets('forced unsubscribe hides the thread and blocks direct reentry', (
    tester,
  ) async {
    final api = groupApi();
    final (:realtime, api: _) = await pumpChats(tester, api: api);
    await openChat(tester);
    final subscription = realtime.subscription!;
    final context = tester.element(find.byKey(const Key('chat-input')));
    final router = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appRouterProvider);

    api
      ..chats.clear()
      ..readError = groupDenied
      ..listError = groupDenied;
    subscription.emitStatus(
      RealtimeChannelStatus(
        channel: subscription.channel,
        phase: RealtimeSubscriptionPhase.unsubscribed,
        failure: const RealtimeFailure(RealtimeFailureKind.forbidden),
      ),
    );
    await tester.pumpAndSettle();

    expect(subscription.closed, isTrue);
    expect(find.text('Chat unavailable'), findsOneWidget);
    expect(find.text('Meet in the hall'), findsNothing);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    expect(find.byTooltip('Chat notifications'), findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-tile-$testChatId')), findsNothing);

    unawaited(router.push<void>(AppRoutes.chatOf(testChatId)));
    await tester.pumpAndSettle();
    expect(find.text('Chat unavailable'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    expect(realtime.subscribeCalls, 1);

    api
      ..readError = null
      ..listError = null
      ..chats.add(groupApi().chats.single);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
    expect(find.byTooltip('Chat notifications'), findsOneWidget);
    expect(realtime.subscribeCalls, 2);
  });

  testWidgets('a purchase group stops sending after an API denial', (
    tester,
  ) async {
    final api = groupApi(kind: 'purchase')..sendError = groupDenied;
    final (:realtime, api: _) = await pumpChats(tester, api: api);
    await openChat(tester);
    final subscription = realtime.subscription!;

    await tester.enterText(find.byKey(const Key('chat-input')), 'My order');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(api.sendCalls, hasLength(1));
    expect(subscription.closed, isTrue);
    expect(find.text('Chat unavailable'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
  });

  testWidgets('a long city time wraps inside the message bubble', (
    tester,
  ) async {
    final server = FakeHttpAdapter(
      me: {
        ...userJson,
        ...filledProfileJson,
        'city_timezone': 'Pacific/Kiritimati',
      },
    );
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Long time'),
        ],
      },
    );
    await pumpChats(tester, api: api, server: server);
    await openChat(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Kiritimati'), findsOneWidget);
  });

  testWidgets('opens a dialog from a listing author', (tester) async {
    final server =
        FakeHttpAdapter(
          feed: pageJson([
            listingJson(author: otherId, authorName: 'Maria Petrova'),
          ]),
        )..route(
          (options) => options.path == '/api/v1/auth/token/refresh'
              ? jsonBody(200, tokensJson(1))
              : jsonBody(
                  200,
                  listingJson(author: otherId, authorName: 'Maria Petrova'),
                ),
        );
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    );
    await pumpChats(tester, api: api, server: server);

    await tester.tap(find.text('A desk'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('listing-chat')), findsOneWidget);
    await tester.tap(find.byKey(const Key('listing-chat')));
    await tester.pumpAndSettle();

    expect(api.createCalls, hasLength(1));
    expect(api.createCalls.single.recipientId, otherId);
    expect(api.createCalls.single.listingId, 'listing-1');
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
  });

  testWidgets('a refused new dialog is explained and stays on the listing', (
    tester,
  ) async {
    final server =
        FakeHttpAdapter(
          feed: pageJson([
            listingJson(author: otherId, authorName: 'Maria Petrova'),
          ]),
        )..route(
          (options) => options.path == '/api/v1/auth/token/refresh'
              ? jsonBody(200, tokensJson(1))
              : jsonBody(
                  200,
                  listingJson(author: otherId, authorName: 'Maria Petrova'),
                ),
        );
    final api = FakeChatApi()
      ..createError = const ProblemFailure(
        Problem(
          type: 'urn:problem:campus:chat_forbidden',
          title: 'Forbidden',
          status: 403,
          code: ProblemCode.chatForbidden,
        ),
      );
    await pumpChats(tester, api: api, server: server);

    await tester.tap(find.text('A desk'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('listing-chat')));
    await tester.pumpAndSettle();

    expect(
      find.text('Personal messaging with this user is unavailable.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('listing-chat-error')), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
  });

  testWidgets('a graduate writes in an existing dialog', (tester) async {
    final server = FakeHttpAdapter(
      me: {
        ...userJson,
        ...filledProfileJson,
        'account_type': 'former_employee',
      },
    );
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    );
    await pumpChats(tester, api: api, server: server);
    await openChat(tester);

    await tester.enterText(find.byKey(const Key('chat-input')), 'Hello there');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(api.createCalls, isEmpty);
    expect(api.sendCalls, hasLength(1));
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.byKey(const Key('chat-messages')), findsOneWidget);
  });

  testWidgets('a queued message has its own status and never looks delivered', (
    tester,
  ) async {
    final api =
        FakeChatApi(
            chats: [chatJson(id: testChatId)],
            messages: {testChatId: []},
          )
          ..sendError = const ProblemFailure(
            Problem(
              type: 'urn:problem:campus:chat_message_conflict',
              title: 'Conflict',
              status: 409,
              code: ProblemCode.chatMessageConflict,
            ),
          );
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.enterText(find.byKey(const Key('chat-input')), 'Failed text');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(find.text('Failed text'), findsOneWidget);
    expect(find.text('Not sent'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.byKey(const Key('chat-messages')), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Failed text'), findsNothing);
    expect(find.text('Not sent'), findsNothing);
  });

  testWidgets('a pending message says so while the request is in flight', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    );
    final gate = Completer<void>();
    api.sendGate = gate;
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.enterText(find.byKey(const Key('chat-input')), 'Waiting');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pump();

    expect(find.text('Sending…'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('Sending…'), findsNothing);
  });

  testWidgets('an unavailable dialog shows a localized error and retries', (
    tester,
  ) async {
    final api =
        FakeChatApi(
            chats: [chatJson(id: testChatId)],
            messages: {testChatId: []},
          )
          ..listError = const ProblemFailure(
            Problem(
              type: 'urn:problem:campus:chat_not_found',
              title: 'Chat not found',
              status: 404,
              code: ProblemCode.chatNotFound,
            ),
          );
    await pumpChats(tester, api: api);
    await openChat(tester);

    expect(find.text('Chat unavailable'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    // The history is loaded again after the retry.
    api.messages[testChatId]!.add(
      messageJson(chatId: testChatId, sequence: 1, text: 'Recovered'),
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
  });

  testWidgets('an offline restart shows the saved queue without history', (
    tester,
  ) async {
    final database = createTestDatabase();
    final store = ChatStore(database);
    const owner = 'test-session-cache';
    await store.enqueue(
      owner: owner,
      chatId: testChatId,
      clientId: '01890a5d-ac96-774b-bcce-b302099a8061',
      idempotencyKey: '01890a5d-ac96-774b-bcce-b302099a8062',
      text: 'Saved offline',
      createdAt: DateTime.utc(2026, 11, 14, 12),
    );
    await store.upsertDialogs(owner, [chatJson(id: testChatId)]);
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    )..sendError = const NetworkFailure();
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      network: Stream.value(false),
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        chatApiProvider.overrideWithValue(api),
        chatRealtimeProvider.overrideWithValue(FakeChatRealtime()),
        chatConfigProvider.overrideWithValue(
          const ChatConfig(maxMessageLength: 4000, retryDelays: []),
        ),
      ],
    );

    await openChat(tester);

    expect(find.text('Saved offline'), findsOneWidget);
    expect(api.sendCalls, isEmpty);
    expect(
      find.text(
        'No network. The message will be sent when the connection returns.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an older-page error stays at the top and can be retried', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Oldest'),
          messageJson(chatId: testChatId, sequence: 2, text: 'Newest'),
        ],
      },
    )..pageLimit = 1;
    await pumpChats(tester, api: api);
    await openChat(tester);
    expect(find.byKey(const Key('chat-load-older')), findsOneWidget);

    api.listError = const NetworkFailure();
    await tester.tap(find.byKey(const Key('chat-load-older')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-older-error')), findsOneWidget);
    expect(find.byKey(const Key('chat-form-error')), findsNothing);

    await tester.tap(find.byKey(const Key('chat-load-older')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-older-error')), findsNothing);
    expect(find.text('Oldest'), findsOneWidget);
  });

  testWidgets('older history and realtime keep the viewport and draft', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          for (var sequence = 1; sequence <= 30; sequence++)
            messageJson(
              chatId: testChatId,
              sequence: sequence,
              text: 'Message $sequence',
            ),
        ],
      },
    )..pageLimit = 20;
    final (:realtime, api: _) = await pumpChats(tester, api: api);
    await openChat(tester);

    final input = find.byKey(const Key('chat-input'));
    await tester.enterText(input, 'A draft stays mine');
    final list = find.byKey(const Key('chat-messages'));
    await tester.drag(list, const Offset(0, 10000));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('chat-load-older')));
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable.first).position;
    expect(position.pixels, lessThan(position.maxScrollExtent));

    await tester.tap(find.byKey(const Key('chat-load-older')));
    await tester.pumpAndSettle();

    final after = tester.state<ScrollableState>(scrollable.first).position;
    expect(after.pixels, greaterThan(0));
    expect(after.pixels, lessThan(after.maxScrollExtent));
    expect(find.text('Message 10'), findsOneWidget);
    final anchoredPixels = after.pixels;

    api.messages[testChatId]!.add(
      messageJson(chatId: testChatId, sequence: 31, text: 'A new message'),
    );
    realtime.emit();
    await tester.pumpAndSettle();

    expect(after.pixels, anchoredPixels);
    expect(
      tester.widget<TextField>(input).controller!.text,
      'A draft stays mine',
    );
  });

  testWidgets('a failed realtime refresh offers a stale-state retry', (
    tester,
  ) async {
    final realtime = FakeChatRealtime();
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'First'),
        ],
      },
    );
    await pumpChats(tester, api: api, realtime: realtime);
    await openChat(tester);

    api.listError = const NetworkFailure();
    api.messages[testChatId]!.add(
      messageJson(chatId: testChatId, sequence: 2, text: 'From another device'),
    );
    realtime.emit();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-sync-error')), findsOneWidget);
    expect(find.text('From another device'), findsNothing);

    await tester.tap(find.byKey(const Key('chat-sync-retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-sync-error')), findsNothing);
    expect(find.text('From another device'), findsOneWidget);
  });

  testWidgets('a failed next dialogs page can be retried', (tester) async {
    final ids = [
      for (var index = 0; index < 12; index++)
        '01890a5d-ac96-774b-bcce-b302099a${(0x8060 + index).toRadixString(16).padLeft(4, '0')}',
    ];
    final api = FakeChatApi(chats: [for (final id in ids) chatJson(id: id)])
      ..listChatsPageLimit = 10;
    await pumpChats(tester, api: api);
    await openChats(tester);

    api.listChatsError = const NetworkFailure();
    await tester.drag(
      find.byKey(const Key('chats-list')),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    // The footer is lazily built; scroll it into the viewport.
    await tester.drag(
      find.byKey(const Key('chats-list')),
      const Offset(0, -1000),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chats-more-error')), findsOneWidget);
    expect(find.byKey(const Key('chats-more-loading')), findsNothing);

    await tester.tap(find.byKey(const Key('chats-more-retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chats-more-error')), findsNothing);
    await tester.drag(
      find.byKey(const Key('chats-list')),
      const Offset(0, -1000),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('chat-tile-${ids.last}')), findsOneWidget);
  });

  testWidgets('blocking from a chat keeps history and hides the composer', (
    tester,
  ) async {
    final privacy = FakePrivacyApi();
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId, peerReadThroughSequence: 1)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Before block'),
        ],
      },
    );
    await pumpChats(tester, api: api, privacyApi: privacy);
    await openChat(tester);
    expect(find.text('Before block'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Read by recipient')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-block')));
    await tester.pumpAndSettle();
    expect(find.text('Block this user?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat-block-confirm')));
    await tester.pumpAndSettle();

    expect(privacy.blockCalls.single.userId, otherId);
    expect(privacy.blockCalls.single.key, isNotEmpty);
    expect(find.byKey(const Key('chat-blocked-banner')), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    expect(find.text('Before block'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Read by recipient')), findsNothing);
    expect(find.text('The user is blocked.'), findsOneWidget);
  });

  testWidgets('a blocked chat can be unblocked from the dialog', (
    tester,
  ) async {
    final privacy = FakePrivacyApi()..blocks.add(blockedUser());
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    );
    await pumpChats(tester, api: api, privacyApi: privacy);
    await openChat(tester);
    expect(find.byKey(const Key('chat-blocked-banner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-unblock')));
    await tester.pumpAndSettle();

    expect(privacy.unblockCalls.single.userId, otherId);
    expect(find.byKey(const Key('chat-blocked-banner')), findsNothing);
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
    expect(find.text('The user is unblocked.'), findsOneWidget);
  });

  testWidgets(
    'a failed block keeps the dialog usable and retries with the same key',
    (tester) async {
      final privacy = FakePrivacyApi()..blockError = const NetworkFailure();
      final api = FakeChatApi(
        chats: [chatJson(id: testChatId)],
        messages: {testChatId: []},
      );
      await pumpChats(tester, api: api, privacyApi: privacy);
      await openChat(tester);

      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-block')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-block-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat-privacy-error')), findsOneWidget);
      expect(
        find.text(
          "Can't reach the server. Check your internet connection and try again.",
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('chat-blocked-banner')), findsNothing);
      expect(find.byKey(const Key('chat-input')), findsOneWidget);

      privacy.blockError = null;
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-block')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-block-confirm')));
      await tester.pumpAndSettle();

      expect(privacy.blockCalls.map((call) => call.key).toSet(), hasLength(1));
      expect(find.byKey(const Key('chat-blocked-banner')), findsOneWidget);
    },
  );

  testWidgets('a participant blocked on a later blacklist page is recognized', (
    tester,
  ) async {
    final privacy = FakePrivacyApi()..pageSize = 1;
    privacy.blocks.addAll([
      blockedUser(id: secondBlockedUserId),
      blockedUser(),
    ]);
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {testChatId: []},
    );
    await pumpChats(tester, api: api, privacyApi: privacy);
    await openChat(tester);

    expect(find.byKey(const Key('chat-blocked-banner')), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-unblock')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-block')), findsNothing);
  });

  testWidgets('a general chat keeps the composer and has no block action', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId, kind: 'general')],
      messages: {testChatId: []},
    );
    await pumpChats(tester, api: api, privacyApi: FakePrivacyApi());
    await openChat(tester);

    expect(find.byKey(const Key('chat-menu')), findsNothing);
    expect(find.byKey(const Key('chat-blocked-banner')), findsNothing);
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
  });

  testWidgets('the Chats destination opens from the Profile branch', (
    tester,
  ) async {
    await pumpChats(tester);
    await tester.tap(find.byKey(const Key('shell-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Chats'), findsOneWidget);
  });

  testWidgets('replies with a visible quote and clears it after sending', (
    tester,
  ) async {
    final quoted = messageJson(
      chatId: testChatId,
      sequence: 1,
      text: 'Original',
      senderId: otherId,
    );
    final mine = messageJson(chatId: testChatId, sequence: 2, text: 'Mine');
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [quoted, mine],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.tap(
      find.byKey(ValueKey('chat-message-menu-${quoted.clientId}')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-action-reply')), findsOneWidget);
    expect(find.byKey(const Key('chat-action-edit')), findsNothing);
    expect(find.byKey(const Key('chat-action-delete')), findsNothing);
    expect(find.byKey(const Key('chat-action-report')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat-action-reply')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-quote')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('chat-input')), 'Answer');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(api.sendCalls, hasLength(1));
    expect(api.sendCalls.single.replyToId, quoted.id);
    expect(api.sendCalls.single.text, 'Answer');
    expect(find.byKey(const Key('chat-quote')), findsNothing);
  });

  testWidgets(
    'keeps the selected evidence preview when chat history is edited',
    (tester) async {
      final target = messageJson(
        chatId: testChatId,
        sequence: 1,
        text: 'Reported text',
        senderId: otherId,
      );
      final evidence = messageJson(
        chatId: testChatId,
        sequence: 2,
        text: 'Evidence before edit',
        senderId: otherId,
      );
      final api = FakeChatApi(
        chats: [chatJson(id: testChatId)],
        messages: {
          testChatId: [target, evidence],
        },
      );
      final server = FakeHttpAdapter()
        ..route(
          (options) => switch (options.path) {
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            '/api/v1/complaint-reasons' => jsonBody(200, complaintReasonsJson),
            _ => problemBody(404, 'not_found'),
          },
        );
      await pumpChats(tester, api: api, server: server);
      await openChat(tester);
      final history = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('chat-input'))),
        listen: false,
      ).read(chatHistoryProvider(testChatId).notifier);

      await tester.tap(
        find.byKey(ValueKey('chat-message-menu-${target.clientId}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-action-report')));
      await tester.pumpAndSettle();
      final choose = find.text('Choose more messages');
      await tester.ensureVisible(choose);
      await tester.tap(choose);
      await tester.pumpAndSettle();
      await tester.tap(find.text(evidence.text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Attach selected'));
      await tester.pumpAndSettle();
      expect(find.text(evidence.text), findsOneWidget);

      const changed = 'Evidence after edit';
      await history.applyMessage(
        messageJson(
          chatId: testChatId,
          sequence: evidence.sequence,
          senderId: otherId,
          text: changed,
          version: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(evidence.text), findsOneWidget);
      expect(find.text(changed), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(changed), findsOneWidget);
    },
  );

  testWidgets('edits an own message and marks it as edited', (tester) async {
    final message = messageJson(
      chatId: testChatId,
      sequence: 1,
      text: 'Before',
    );
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [message],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.tap(
      find.byKey(ValueKey('chat-message-menu-${message.clientId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-action-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-edit-input')), 'After');
    await tester.tap(find.byKey(const Key('chat-edit-save')));
    await tester.pumpAndSettle();

    expect(api.editCalls, hasLength(1));
    expect(api.editCalls.single.text, 'After');
    expect(api.editCalls.single.key, isNotEmpty);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Before'), findsNothing);
    expect(
      find.byKey(ValueKey('chat-edited-${message.clientId}')),
      findsOneWidget,
    );
  });

  testWidgets('retries a failed edit with the same Idempotency-Key', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Before'),
        ],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);
    await tester.tap(
      find.byKey(
        const ValueKey('chat-message-menu-01890a5d-ac96-774b-bcce-b302099a801'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-action-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-edit-input')), 'After');

    api.editError = const NetworkFailure();
    await tester.tap(find.byKey(const Key('chat-edit-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-edit-error')), findsOneWidget);
    expect(api.editCalls, hasLength(1));

    await tester.tap(find.byKey(const Key('chat-edit-save')));
    await tester.pumpAndSettle();

    expect(api.editCalls, hasLength(2));
    expect(api.editCalls[1].key, api.editCalls[0].key);
    expect(find.text('After'), findsOneWidget);
  });

  testWidgets('shows a server refusal of an edit and keeps the message', (
    tester,
  ) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Before'),
        ],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);
    await tester.tap(
      find.byKey(
        const ValueKey('chat-message-menu-01890a5d-ac96-774b-bcce-b302099a801'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-action-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-edit-input')), 'After');

    api.editError = const ProblemFailure(
      Problem(
        type: 'urn:problem:campus:chat_forbidden',
        title: 'Forbidden',
        status: 403,
        code: ProblemCode.chatForbidden,
      ),
    );
    await tester.tap(find.byKey(const Key('chat-edit-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-edit-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat-edit-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsNothing);
  });

  testWidgets('deletes an own message after confirmation', (tester) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(chatId: testChatId, sequence: 1, text: 'Remove me'),
        ],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);

    await tester.tap(
      find.byKey(
        const ValueKey('chat-message-menu-01890a5d-ac96-774b-bcce-b302099a801'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-action-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-delete-confirm')));
    await tester.pumpAndSettle();

    expect(api.deleteCalls, hasLength(1));
    expect(find.text('Remove me'), findsNothing);
  });

  testWidgets('ordinary chat voice asks, records and discards only on taps', (
    tester,
  ) async {
    final capture = _VoiceCaptureFixture();
    addTearDown(capture.dispose);
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [chatVoiceCaptureProvider.overrideWithValue(capture)],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-attach-voice')));
    await tester.pumpAndSettle();
    expect(capture.calls, ['activate']);
    final dialog = find.byType(ChatVoiceComposer);
    Finder within(String text) => find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextButton, text),
    );
    final l = tester.element(dialog).l10n;
    await tester.tap(within(l.chatVoicePermission));
    await tester.pumpAndSettle();
    expect(capture.calls, ['activate', 'permission']);
    await tester.tap(within(l.chatVoiceRecord));
    await tester.pump();
    expect(capture.calls, ['activate', 'permission', 'start']);
    await tester.tap(within(l.chatVoiceStop));
    await tester.pumpAndSettle();
    expect(capture.calls, ['activate', 'permission', 'start', 'finish']);
    expect(within(l.chatVoicePlay), findsOneWidget);
    expect(api.sendCalls, isEmpty);
    await tester.tap(within(l.chatVoiceDiscard));
    await tester.pumpAndSettle();
    expect(capture.calls.last, 'invalidate');
    expect(dialog, findsNothing);
    expect(api.sendCalls, isEmpty);
  });

  testWidgets('only explicit Retry repeats an ambiguous voice POST', (
    tester,
  ) async {
    const voice = '019625cb-7b27-7000-8000-000000000001';
    const message = '019625cb-7b27-7000-8000-000000000002';
    final capture = _VoiceCaptureFixture();
    addTearDown(capture.dispose);
    final dio = Dio(BaseOptions(baseUrl: 'https://synthetic.invalid'));
    addTearDown(() => dio.close(force: true));
    late String Function() sender;
    final requests = <RequestOptions>[];
    var sends = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          if (options.path.endsWith('/messages')) {
            final body = options.data! as Map<String, Object?>;
            if (++sends == 1) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.receiveTimeout,
                ),
              );
              return;
            }
            handler.resolve(
              Response<Map<String, Object?>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'id': message,
                  'chat_id': testChatId,
                  'client_id': body['client_id'],
                  'sender_id': sender(),
                  'sequence': 1,
                  'text': '🎙',
                  'created_at': '2026-12-13T12:00:00Z',
                  'voice': {'id': voice, 'frame_count': 2},
                },
              ),
            );
          } else {
            final ready = options.method == 'PUT';
            handler.resolve(
              Response<Map<String, Object?>>(
                requestOptions: options,
                statusCode: ready ? 200 : 201,
                data: {
                  'id': voice,
                  'size_bytes': 4,
                  'state': ready ? 'ready' : 'pending',
                  'expires_at': '2099-01-01T00:00:00Z',
                },
              ),
            );
          }
        },
      ),
    );
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatVoiceCaptureProvider.overrideWithValue(capture),
        chatVoiceWireClientProvider.overrideWith((ref) {
          sender = () => ref.read(myProfileProvider).value!.id;
          return ChatVoiceWireClient(
            dio,
            () => ref.read(authStorageProvider).current?.sessionIdentity,
          );
        }),
      ],
    );
    await openChat(tester);
    await tester.tap(find.byKey(const Key('chat-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-attach-voice')));
    await tester.pumpAndSettle();
    final dialog = find.byType(ChatVoiceComposer);
    final l = tester.element(dialog).l10n;
    Finder within(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    await tester.tap(within(l.chatVoicePermission));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextButton, l.chatVoiceRecord),
      ),
    );
    await tester.pump();
    await tester.tap(within(l.chatVoiceStop));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.tap(within(l.chatSend));
    await tester.pumpAndSettle();
    expect(requests.map((request) => request.method), ['POST', 'PUT', 'POST']);
    expect(within(l.chatVoiceNotDelivered), findsOneWidget);
    await tester.tap(within(l.chatVoiceRetry));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(requests.map((request) => request.method), [
      'POST',
      'PUT',
      'POST',
      'POST',
    ]);
    expect(requests[2].data, requests[3].data);
    expect(
      requests[2].headers[idempotencyKeyHeader],
      requests[3].headers[idempotencyKeyHeader],
    );
    expect(api.sendCalls, isEmpty);
    expect(find.widgetWithText(TextButton, l.chatVoicePlay), findsOneWidget);
  });

  testWidgets(
    'voice scope closes on account epoch change without status change',
    (tester) async {
      final capture = _VoiceCaptureFixture();
      addTearDown(capture.dispose);
      await pumpChats(
        tester,
        api: FakeChatApi(chats: [chatJson(id: testChatId)]),
        extraOverrides: [chatVoiceCaptureProvider.overrideWithValue(capture)],
      );
      await openChat(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('chat-input'))),
        listen: false,
      );
      await tester.tap(find.byKey(const Key('chat-attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-attach-voice')));
      await tester.pumpAndSettle();
      final dialog = find.byType(ChatVoiceComposer);
      final l = tester.element(dialog).l10n;
      expect(capture.calls, ['activate']);
      unawaited(
        container
            .read(authStorageProvider)
            .write(
              const AuthToken(
                accessToken: 'synthetic-new-user',
                refreshToken: 'synthetic-new-user-token',
              ),
            ),
      );
      await tester.pumpAndSettle();
      expect(capture.calls, ['activate', 'invalidate']);
      expect(
        find.descendant(of: dialog, matching: find.text(l.chatVoicePermission)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'root chat can play its dialog and revocation releases the clip',
    (tester) async {
      const voice = '019625cb-7b27-7000-8000-000000000009';
      const message = '019625cb-7b27-7000-8000-000000000010';
      const channel = MethodChannel('synthetic.chat_voice_player');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return switch (call.method) {
          'bind' || 'open' || 'play' => true,
          'revoke' || 'release' => null,
          _ => throw StateError('unexpected synthetic player operation'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final wave = chatVoiceLocalWave(Uint8List.fromList([0, 0, 1, 0]));
      final paths = <String>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://synthetic.invalid'))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              paths.add(options.path);
              handler.resolve(
                Response<ResponseBody>(
                  requestOptions: options,
                  data: ResponseBody.fromBytes(wave, 200),
                  statusCode: 200,
                  headers: Headers.fromMap({
                    Headers.contentTypeHeader: ['audio/wav'],
                    Headers.contentLengthHeader: [wave.length.toString()],
                  }),
                ),
              );
            },
          ),
        );
      addTearDown(() => dio.close(force: true));
      await pumpChats(
        tester,
        api: FakeChatApi(
          chats: [chatJson(id: testChatId)],
          messages: {
            testChatId: [
              messageJson(
                chatId: testChatId,
                sequence: 1,
                id: message,
                text: '🎙',
                voice: const ChatVoiceOutput(id: voice, frameCount: 2),
              ),
            ],
          },
        ),
        extraOverrides: [
          chatVoiceWireClientProvider.overrideWith(
            (ref) => ChatVoiceWireClient(
              dio,
              () => ref.read(authStorageProvider).current?.sessionIdentity,
            ),
          ),
          chatVoiceAndroidPlayerProvider.overrideWith((ref) {
            final player = ChatVoiceAndroidPlayer(channel: channel);
            ref.onDispose(player.dispose);
            return player;
          }),
        ],
      );
      final shell = tester.element(find.byKey(const Key('shell-chats')));
      final root = Navigator.of(shell, rootNavigator: true);
      unawaited(
        root.push<void>(
          MaterialPageRoute(builder: (_) => const ChatScreen(id: testChatId)),
        ),
      );
      await tester.pumpAndSettle();
      final screen = find.byType(ChatScreen);
      final ctx = tester.element(screen);
      expect(ModalRoute.of(ctx)?.navigator, same(root));
      final l = ctx.l10n;
      final container = ProviderScope.containerOf(ctx, listen: false);
      await tester.tap(
        find.descendant(
          of: screen,
          matching: find.widgetWithText(TextButton, l.chatVoicePlay),
        ),
      );
      await tester.pumpAndSettle();
      final dialog = find.byType(ChatVoicePlaybackDialog);
      expect(dialog, findsOneWidget);
      expect(paths, isEmpty);
      final play = find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextButton, l.chatVoicePlay),
      );
      expect(tester.widget<TextButton>(play).onPressed, isNotNull);
      await tester.tap(play);
      await tester.pumpAndSettle();
      expect(paths, [
        '/api/v1/chats/$testChatId/messages/$message/voice/$voice/content',
      ]);
      expect(methods, ['bind', 'open', 'play']);
      expect(
        find.descendant(of: dialog, matching: find.text(l.chatVoicePause)),
        findsOneWidget,
      );
      unawaited(container.read(chatAccessProvider.notifier).revoke(testChatId));
      await tester.pumpAndSettle();
      for (var i = 0; i < 10 && !methods.contains('release'); i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(methods, ['bind', 'open', 'play', 'revoke', 'release']);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(l.chatVoiceUnavailable),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'permission granted before Android resume never starts recording',
    (tester) async {
      final gate = Completer<bool>();
      final capture = _VoiceCaptureFixture()..permissionReply = gate;
      addTearDown(capture.dispose);
      await pumpChats(
        tester,
        api: FakeChatApi(chats: [chatJson(id: testChatId)]),
        extraOverrides: [chatVoiceCaptureProvider.overrideWithValue(capture)],
      );
      await openChat(tester);
      await tester.tap(find.byKey(const Key('chat-attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-attach-voice')));
      await tester.pumpAndSettle();
      final dialog = find.byType(ChatVoiceComposer);
      final l = tester.element(dialog).l10n;
      Finder button(String name) => find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextButton, name),
      );
      await tester.tap(button(l.chatVoicePermission));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      gate.complete(true);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextButton>(button(l.chatVoiceRecord)).onPressed,
        isNull,
      );
      expect(capture.calls, ['activate', 'permission']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextButton>(button(l.chatVoiceRecord)).onPressed,
        isNotNull,
      );
      expect(capture.calls, ['activate', 'permission']);
    },
  );

  Future<void> chooseDocument(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('chat-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-attach-document')));
    await tester.pumpAndSettle();
  }

  testWidgets('access revoked during picker discards its late result', (
    tester,
  ) async {
    final picker = Completer<XFile?>();
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatDocumentPickerProvider.overrideWithValue((_) => picker.future),
      ],
    );
    await openChat(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('chat-input'))),
      listen: false,
    );
    await chooseDocument(tester);
    unawaited(container.read(chatAccessProvider.notifier).revoke(testChatId));
    await tester.pumpAndSettle();
    picker.complete(_chatFile());
    await tester.pumpAndSettle();
    expect(find.text('agenda.txt'), findsNothing);
    expect(api.sendCalls, isEmpty);
  });

  testWidgets('old account document upload cannot enqueue after token swap', (
    tester,
  ) async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final transport = _ChatUploadGate(dio);
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatDocumentPickerProvider.overrideWithValue((_) async => _chatFile()),
        chatDocumentTransportProvider.overrideWithValue(transport),
      ],
    );
    await openChat(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('chat-input'))),
      listen: false,
    );
    await chooseDocument(tester);
    expect(find.text('agenda.txt'), findsOneWidget);
    expect(transport.started.isCompleted, isFalse);
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pump();
    expect(transport.started.isCompleted, isTrue);
    unawaited(
      container
          .read(authStorageProvider)
          .write(
            const AuthToken(
              accessToken: 'different-synthetic-account',
              refreshToken: 'synthetic-refresh-different-synthetic-account',
            ),
          ),
    );
    await tester.pump();
    transport.reply.complete('old-account-document');
    await tester.pumpAndSettle();
    expect(api.sendCalls, isEmpty);
    expect(find.text('agenda.txt'), findsNothing);
  });

  testWidgets('sends a selected document without requiring a caption', (
    tester,
  ) async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final transport = _ChatUploadGate(dio);
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatDocumentPickerProvider.overrideWithValue((_) async => _chatFile()),
        chatDocumentTransportProvider.overrideWithValue(transport),
      ],
    );
    await openChat(tester);
    await chooseDocument(tester);
    expect(find.text('agenda.txt'), findsOneWidget);
    expect(transport.started.isCompleted, isFalse);
    expect(api.sendCalls, isEmpty);

    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pump();
    expect(transport.started.isCompleted, isTrue);
    expect(api.sendCalls, isEmpty);
    transport.reply.complete('only-document');
    await tester.pumpAndSettle();

    final sent = api.sendCalls.single;
    expect(sent.text, isEmpty);
    expect(sent.documentIds, ['only-document']);
    expect(find.text('agenda.txt'), findsNothing);
  });

  for (final deleted in [false, true]) {
    testWidgets(
      deleted
          ? 'deleted message cannot save a delayed document download'
          : 'explicitly saves the exact visible document',
      (tester) async {
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        final transport = _ChatDownloadGate(dio);
        var saves = 0;
        final row = MessageOutput.fromJson({
          ...messageJson(
            chatId: testChatId,
            sequence: 1,
            senderId: otherId,
          ).toJson(),
          'documents': [
            {
              'id': 'received-document',
              'name': 'agenda.txt',
              'media_type': 'text/plain',
              'size_bytes': 3,
            },
          ],
        });
        final api = FakeChatApi(
          chats: [chatJson(id: testChatId)],
          messages: {
            testChatId: [row],
          },
        );
        await pumpChats(
          tester,
          api: api,
          extraOverrides: [
            chatDocumentTransportProvider.overrideWithValue(transport),
            chatDocumentSaverProvider.overrideWithValue((
              name,
              type,
              bytes,
            ) async {
              expect(name, 'agenda.txt');
              expect(type, 'text/plain');
              expect(bytes, [65, 66, 67]);
              saves++;
            }),
          ],
        );
        await openChat(tester);
        final save = find.byTooltip('Save document');
        expect(save, findsOneWidget);
        expect(transport.calls, isEmpty);
        await tester.tap(save);
        await tester.pump();
        expect(transport.calls.single, (
          chat: testChatId,
          message: row.id,
          document: 'received-document',
        ));

        if (deleted) {
          final history = ProviderScope.containerOf(
            tester.element(find.byKey(const Key('chat-input'))),
            listen: false,
          ).read(chatHistoryProvider(testChatId).notifier);
          api.messages[testChatId]?.clear();
          await history.removeMessage(row.id, sequence: row.sequence);
          await tester.pumpAndSettle();
          expect(save, findsNothing);
        }
        transport.reply.complete(Uint8List.fromList([65, 66, 67]));
        await tester.pumpAndSettle();
        expect(saves, deleted ? 0 : 1);
      },
    );
  }

  testWidgets('sends a ready photo and clears the attachment', (tester) async {
    final uploader = FakeChatPhotoUploader();
    final picker = FakePhotoPicker(galleryFiles: [testImage('one.png')]);
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatPhotoUploaderProvider.overrideWithValue(uploader),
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
    await openChat(tester);

    await tester.tap(find.byKey(const Key('chat-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-attach-gallery')));
    await tester.pumpAndSettle();

    expect(uploader.calls, hasLength(1));
    expect(find.byKey(const Key('chat-photo-strip')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('chat-input')), 'With photo');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(api.sendCalls, hasLength(1));
    expect(api.sendCalls.single.photoIds, ['upload-1']);
    expect(find.byKey(const Key('chat-photo-strip')), findsNothing);
  });

  testWidgets('a rejected photo blocks the send and asks to fix it', (
    tester,
  ) async {
    final uploader = FakeChatPhotoUploader()..statuses.add('rejected');
    final picker = FakePhotoPicker(galleryFiles: [testImage('bad.png')]);
    final api = FakeChatApi(chats: [chatJson(id: testChatId)]);
    await pumpChats(
      tester,
      api: api,
      extraOverrides: [
        chatPhotoUploaderProvider.overrideWithValue(uploader),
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
    await openChat(tester);

    await tester.tap(find.byKey(const Key('chat-attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-attach-gallery')));
    await tester.pumpAndSettle();

    expect(
      find.text('The photo was not processed or expired. Add it again.'),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const Key('chat-input')), 'With photo');
    await tester.tap(find.byKey(const Key('chat-send')));
    await tester.pumpAndSettle();

    expect(api.sendCalls, isEmpty);
    expect(find.byKey(const Key('chat-form-error')), findsOneWidget);
  });

  testWidgets('shows signed photos of a delivered message', (tester) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [
          messageJson(
            chatId: testChatId,
            sequence: 1,
            text: 'Look',
            photoIds: const ['photo-1'],
          ),
        ],
      },
    );
    api.messagePhotos['server-1'] = [
      ChatPhotoOutput(
        id: 'photo-1',
        url: 'https://storage.test/photo-1',
        previewUrl: 'https://storage.test/photo-1-preview',
        expiresAt: DateTime.now().add(const Duration(minutes: 4)),
      ),
    ];
    await pumpChats(tester, api: api);
    await openChat(tester);

    expect(api.messagePhotoCalls, hasLength(1));
    expect(find.byType(CampusPhoto), findsOneWidget);
  });

  testWidgets('removes a message the server reports as already deleted', (
    tester,
  ) async {
    final message = messageJson(
      chatId: testChatId,
      sequence: 1,
      text: 'Gone already',
    );
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [message],
      },
    );
    await pumpChats(tester, api: api);
    await openChat(tester);
    await tester.tap(
      find.byKey(ValueKey('chat-message-menu-${message.clientId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-action-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat-edit-input')), 'Never');

    api.editError = const ProblemFailure(
      Problem(
        type: 'urn:problem:campus:chat_message_deleted',
        title: 'Deleted',
        status: 404,
        code: ProblemCode.chatMessageDeleted,
      ),
    );
    await tester.tap(find.byKey(const Key('chat-edit-save')));
    await tester.pumpAndSettle();

    expect(find.text('Gone already'), findsNothing);
    expect(find.byKey(const Key('chat-action-error')), findsOneWidget);
  });
}

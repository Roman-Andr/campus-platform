import 'dart:async';

import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/application/chat_config.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/data/chat_pins_api.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import 'chat_fixtures.dart';

class _Pins implements ChatPinsApi {
  bool manage = false;
  List<ChatPin> items = [];
  Completer<ChatPins>? deferred;
  Object? listFailure;
  Future<void>? mutation;
  final calls = <CancelToken>[];
  final updates = <({ChatPin pin, bool pinned, String key})>[];

  @override
  Future<ChatPins> list(String chat, Object owner, CancelToken cancel) async {
    expect(chat, testChatId);
    calls.add(cancel);
    if (listFailure case final error?) throw error;
    return await deferred?.future ??
        (canManage: manage, items: List<ChatPin>.of(items));
  }

  @override
  Future<void> setPinned(
    String chat,
    ChatPin pin,
    bool pinned,
    String key,
    Object owner,
    CancelToken cancel,
  ) async {
    expect(chat, testChatId);
    updates.add((pin: pin, pinned: pinned, key: key));
    await mutation;
    if (pinned) {
      items.add(pin);
    } else {
      items.remove(pin);
    }
  }
}

DioException _missing(String code) {
  final request = RequestOptions(path: '/chat/pins');
  return DioException.badResponse(
    statusCode: 404,
    requestOptions: request,
    response: Response<Map<String, Object?>>(
      requestOptions: request,
      statusCode: 404,
      data: {
        'type': 'about:blank',
        'title': 'Not found',
        'status': 404,
        'code': code,
      },
    ),
  );
}

void main() {
  final first = messageJson(
    id: 'canonical-message',
    chatId: testChatId,
    sequence: 7,
    text: 'A real message',
  );
  final pin = (messageId: first.id, sequence: first.sequence);
  const header = Key('chat-pins-open');

  Future<FakeChatApi> open(WidgetTester tester, _Pins pins) async {
    final api = FakeChatApi(
      chats: [chatJson(id: testChatId)],
      messages: {
        testChatId: [first],
      },
    );
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(api),
        chatConfigProvider.overrideWithValue(
          const ChatConfig(maxMessageLength: 4000, retryDelays: []),
        ),
        chatPinsApiProvider.overrideWithValue(pins),
      ],
    );
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-tile-$testChatId')));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> messageMenu(WidgetTester tester) async {
    await tester.tap(
      find.byKey(ValueKey('chat-message-menu-${first.clientId}')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an active non-manager can read pins, but cannot manage them', (
    tester,
  ) async {
    final pins = _Pins()..items = [pin];
    await open(tester, pins);
    await messageMenu(tester);
    expect(find.byKey(const Key('chat-action-pin')), findsNothing);
    expect(find.byKey(const Key('chat-action-unpin')), findsNothing);
    Navigator.of(tester.element(find.byKey(const Key('chat-action-reply'))))
        .pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.text('Message 7'), findsOneWidget);
    expect(pins.updates, isEmpty);
  });

  testWidgets('pin and unpin are distinct explicit actions', (tester) async {
    final pins = _Pins()..manage = true;
    await open(tester, pins);
    await messageMenu(tester);
    await tester.tap(find.byKey(const Key('chat-action-pin')));
    await tester.pumpAndSettle();
    expect(pins.updates.single.pinned, isTrue);
    expect(pins.updates.single.pin, pin);
    await messageMenu(tester);
    await tester.tap(find.byKey(const Key('chat-action-unpin')));
    await tester.pumpAndSettle();
    expect(pins.updates.last.pinned, isFalse);
    expect(pins.updates.first.key, isNot(pins.updates.last.key));
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.text('No pinned messages'), findsOneWidget);
  });

  testWidgets('membership loss discards a late pin snapshot', (tester) async {
    final pins = _Pins()..deferred = Completer<ChatPins>();
    await open(tester, pins);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('chat-input'))),
      listen: false,
    );
    await tester.tap(find.byKey(header));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(pins.calls, hasLength(1));
    unawaited(container.read(chatAccessProvider.notifier).revoke(testChatId));
    await tester.pumpAndSettle();
    pins.deferred!.complete((canManage: true, items: [pin]));
    await tester.pumpAndSettle();
    expect(pins.calls.single.isCancelled, isTrue);
    expect(find.text('Message 7'), findsNothing);
  });

  testWidgets('a pin will not jump to another ID with the same sequence', (
    tester,
  ) async {
    final pins = _Pins()
      ..items = [(messageId: 'a-different-id', sequence: first.sequence)];
    final api = await open(tester, pins);
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Message 7'));
    await tester.pumpAndSettle();
    expect(
      api.listMessageCalls.where((call) => call.ascending == true),
      isNotEmpty,
    );
    expect(find.byKey(const Key('chat-target-7')), findsNothing);
    expect(find.text('A real message'), findsOneWidget);
  });

  testWidgets('a tombstone during an exact pin jump wins over the stale page', (
    tester,
  ) async {
    final pins = _Pins()..items = [pin];
    final api = await open(tester, pins);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('chat-input'))),
      listen: false,
    );
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    final delayedPage = Completer<void>();
    api.listGates[0] = delayedPage;
    await tester.tap(find.text('Message 7'));
    await tester.pumpAndSettle();
    expect(
      api.listMessageCalls.where((call) => call.ascending == true),
      isNotEmpty,
    );

    final removal = container
        .read(chatHistoryProvider(testChatId).notifier)
        .removeMessage(
          first.id,
          sequence: first.sequence,
          version: first.version + 1,
        );
    await tester.pump();
    await removal;
    delayedPage.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-target-7')), findsNothing);
    expect(find.text('A real message'), findsNothing);
    expect(
      find.text('The found message is no longer available.'),
      findsOneWidget,
    );
  });

  testWidgets('pins remain reachable at 320px with 200% text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final pins = _Pins()..items = [pin];
    await open(tester, pins);
    await tester.tap(find.byKey(const Key('chat-header-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.text('Pinned messages'), findsOneWidget);
    expect(find.text('Message 7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing pin mutation never revokes the containing chat', (
    tester,
  ) async {
    final gate = Completer<void>();
    final pins = _Pins()..manage = true;
    await open(tester, pins);
    pins.mutation = gate.future;
    await messageMenu(tester);
    await tester.tap(find.byKey(const Key('chat-action-pin')));
    await tester.pumpAndSettle();
    gate.completeError(_missing('not_found'));
    await tester.pumpAndSettle();
    expect(
      find.text('The found message is no longer available.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
  });

  testWidgets('a mutation failure does not update a covered chat route', (
    tester,
  ) async {
    final gate = Completer<void>();
    final pins = _Pins()..manage = true;
    await open(tester, pins);
    pins.mutation = gate.future;
    await messageMenu(tester);
    await tester.tap(find.byKey(const Key('chat-action-pin')));
    await tester.pumpAndSettle();
    final navigator = Navigator.of(
      tester.element(find.byKey(const Key('chat-input'))),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Another route')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Another route'), findsOneWidget);
    gate.completeError(_missing('not_found'));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    expect(
      find.text('The found message is no longer available.'),
      findsNothing,
    );
  });

  testWidgets('definitive list access loss removes the chat content', (
    tester,
  ) async {
    final pins = _Pins()..listFailure = _missing('chat_not_found');
    await open(tester, pins);
    await tester.tap(find.byKey(header));
    await tester.pumpAndSettle();
    expect(find.text('Pinned messages are unavailable.'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    expect(find.text('A real message'), findsNothing);
  });
}

import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/features/chat/application/chat_access.dart';
import 'package:campus/src/features/chat/application/chat_config.dart';
import 'package:campus/src/features/chat/application/chat_history.dart';
import 'package:campus/src/features/chat/data/chat_api.dart';
import 'package:campus/src/features/chat/data/chat_forward_api.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import 'chat_fixtures.dart';

const _destination = 'destination';
const _other = 'destination-2';
const _forward = Key('chat-action-forward');
const _confirm = Key('chat-forward-confirm');
const _preview = Key('chat-forward-text');

class _Forward implements ChatForwardApi {
  final previewed = <({ChatForwardSource source, String destination})>[];
  final confirmed = <ChatForwardIntent>[];
  final confirmations = <Future<void> Function()>[];
  Future<ForwardPreviewSnapshot>? previewGate;
  Object? previewError;
  CancelToken? previewCancel;

  @override
  Future<PageChatOutput> destinations(
    String? cursor,
    Object owner,
    CancelToken cancel,
  ) async => PageChatOutput(
    nextPage: null,
    items: [
      chatJson(id: testChatId),
      chatJson(id: _destination),
      chatJson(id: _other),
    ],
  );

  @override
  Future<ForwardPreviewSnapshot> preview(
    ChatForwardSource source,
    String destination,
    Object owner,
    CancelToken cancel,
  ) async {
    previewed.add((source: source, destination: destination));
    previewCancel = cancel;
    if (previewError case final error?) throw error;
    return await previewGate ??
        (
          text: 'Exact server snapshot: $destination',
          proof: 'proof_$destination',
          expiresAt: DateTime.utc(2099),
        );
  }

  @override
  Future<void> confirm(
    ChatForwardIntent intent,
    Object owner,
    CancelToken cancel,
  ) async {
    confirmed.add(intent);
    if (confirmations.isNotEmpty) await confirmations.removeAt(0)();
  }
}

DioException _status(int status) {
  final request = RequestOptions(path: '/chats/forwards');
  return DioException.badResponse(
    statusCode: status,
    requestOptions: request,
    response: Response<Object?>(requestOptions: request, statusCode: status),
  );
}

void main() {
  final first = messageJson(
    id: 'message',
    chatId: testChatId,
    sequence: 7,
    text: 'Source UI text, not sent as a draft',
  );

  Future<ProviderContainer> openChat(
    WidgetTester tester,
    _Forward fake, {
    MessageOutput? source,
  }) async {
    await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      overrides: [
        appDatabaseProvider.overrideWithValue(createTestDatabase()),
        chatApiProvider.overrideWithValue(
          FakeChatApi(
            chats: [chatJson(id: testChatId)],
            messages: {
              testChatId: [source ?? first],
            },
          ),
        ),
        chatConfigProvider.overrideWithValue(
          const ChatConfig(maxMessageLength: 4000, retryDelays: []),
        ),
        chatForwardApiProvider.overrideWithValue(fake),
      ],
    );
    await tester.tap(find.byKey(const Key('shell-chats')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-tile-$testChatId')));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byKey(const Key('chat-input'))),
      listen: false,
    );
  }

  Future<void> menu(WidgetTester tester, MessageOutput source) async {
    await tester.tap(
      find.byKey(ValueKey('chat-message-menu-${source.clientId}')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openForward(WidgetTester tester) async {
    await menu(tester, first);
    await tester.tap(find.byKey(_forward));
    await tester.pumpAndSettle();
  }

  Finder candidate(String id) => find.byKey(ValueKey('chat-forward-to-$id'));

  Future<void> pick(WidgetTester tester, String id) async {
    await tester.tap(candidate(id));
    await tester.pumpAndSettle();
  }

  Future<void> tapConfirm(WidgetTester tester) async {
    await tester.tap(find.byKey(_confirm));
    await tester.pumpAndSettle();
  }

  testWidgets('only the explicit confirm forwards the exact server preview', (
    tester,
  ) async {
    final fake = _Forward();
    await openChat(tester, fake);
    await tester.enterText(
      find.byKey(const Key('chat-input')),
      'Keep my draft',
    );
    await openForward(tester);
    expect(candidate(testChatId), findsNothing);
    await pick(tester, _destination);
    expect(
      tester.widget<SelectableText>(find.byKey(_preview)).data,
      'Exact server snapshot: $_destination',
    );
    expect(fake.confirmed, isEmpty);
    expect(fake.previewed.single.source, (
      chatId: testChatId,
      messageId: first.id,
    ));
    await tapConfirm(tester);
    expect(fake.confirmed.single.destination, _destination);
    expect(fake.confirmed.single.proof, 'proof_$_destination');
    expect(fake.confirmed.single.key, isNot(fake.confirmed.single.clientId));
    expect(find.byKey(_preview), findsNothing);
    expect(find.text('Keep my draft'), findsOneWidget);
  });

  testWidgets('changing or closing a preview does not send', (tester) async {
    final fake = _Forward();
    await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    await tester.tap(find.text('Choose another chat'));
    await tester.pumpAndSettle();
    await pick(tester, _other);
    expect(
      tester.widget<SelectableText>(find.byKey(_preview)).data,
      'Exact server snapshot: $_other',
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(fake.previewed.map((call) => call.destination), [
      _destination,
      _other,
    ]);
    expect(fake.confirmed, isEmpty);
  });

  testWidgets('ambiguous manual retry uses the identical proof and UUIDs', (
    tester,
  ) async {
    final fake = _Forward();
    final pending = Completer<void>();
    fake.confirmations.add(() => pending.future);
    await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    await tester.tap(find.byKey(_confirm));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(_confirm)).onPressed, isNull);
    expect(fake.confirmed, hasLength(1));
    pending.completeError(
      DioException.connectionTimeout(
        timeout: const Duration(seconds: 15),
        requestOptions: RequestOptions(path: '/chats/forwards'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('might already have been forwarded'),
      findsOneWidget,
    );
    expect(find.text('Choose another chat'), findsNothing);
    await tapConfirm(tester);
    expect(fake.confirmed, hasLength(2));
    expect(fake.confirmed.last, fake.confirmed.first);
  });

  testWidgets('stale server preview requires new choice and reconfirmation', (
    tester,
  ) async {
    final fake = _Forward()
      ..confirmations.add(() => Future<void>.error(_status(409)));
    await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    await tapConfirm(tester);
    expect(find.byKey(_confirm), findsNothing);
    expect(find.textContaining('preview is no longer current'), findsOneWidget);
    await pick(tester, _destination);
    expect(fake.confirmed, hasLength(1));
  });

  testWidgets('a stale reply after ambiguity cannot start a new intent', (
    tester,
  ) async {
    final fake = _Forward()
      ..confirmations.addAll([
        () => Future<void>.error(_status(503)),
        () => Future<void>.error(_status(409)),
      ]);
    await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    await tapConfirm(tester);
    await tapConfirm(tester);
    expect(
      find.textContaining('might already have been forwarded'),
      findsOneWidget,
    );
    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    expect(candidate(_destination), findsNothing);
    expect(fake.confirmed.last, fake.confirmed.first);
  });

  testWidgets('source deletion during preview discards late server text', (
    tester,
  ) async {
    final gate = Completer<ForwardPreviewSnapshot>();
    final fake = _Forward()..previewGate = gate.future;
    final container = await openChat(tester, fake);
    await openForward(tester);
    await tester.tap(candidate(_destination));
    await tester.pump();
    final removal = container
        .read(chatHistoryProvider(testChatId).notifier)
        .removeMessage(
          first.id,
          sequence: first.sequence,
          version: first.version + 1,
        );
    await tester.pump();
    await removal;
    await tester.pumpAndSettle();
    gate.complete((
      text: 'Late server text',
      proof: 'late',
      expiresAt: DateTime.utc(2099),
    ));
    await tester.pumpAndSettle();
    expect(fake.previewCancel?.isCancelled, isTrue);
    expect(find.text('Late server text'), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    expect(fake.confirmed, isEmpty);
  });

  testWidgets('destination loss removes the exact confirmation', (
    tester,
  ) async {
    final fake = _Forward();
    final container = await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    unawaited(container.read(chatAccessProvider.notifier).revoke(_destination));
    await tester.pumpAndSettle();
    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    expect(candidate(_destination), findsNothing);
    expect(candidate(_other), findsOneWidget);
    expect(fake.confirmed, isEmpty);
  });

  testWidgets('access loss hides a late confirmation already in flight', (
    tester,
  ) async {
    final gate = Completer<void>();
    final fake = _Forward()..confirmations.add(() => gate.future);
    final container = await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    await tester.tap(find.byKey(_confirm));
    await tester.pump();
    unawaited(container.read(chatAccessProvider.notifier).revoke(testChatId));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('might already have been forwarded'),
      findsOneWidget,
    );
    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    expect(fake.confirmed, hasLength(1));
  });

  testWidgets('backend-declined linked content cannot become a stripped send', (
    tester,
  ) async {
    final fake = _Forward()..previewError = _status(422);
    await openChat(tester, fake);
    await openForward(tester);
    await pick(tester, _destination);
    expect(find.byKey(_preview), findsNothing);
    expect(find.byKey(_confirm), findsNothing);
    expect(
      find.textContaining('without links, quotes, or attachments'),
      findsOneWidget,
    );
    expect(fake.confirmed, isEmpty);
  });

  testWidgets('mixed photo messages have no forwarding entry point', (
    tester,
  ) async {
    final fake = _Forward();
    final source = MessageOutput.fromJson({
      ...first.toJson(),
      'photo_ids': ['one-photo'],
    });
    await openChat(tester, fake, source: source);
    await menu(tester, source);
    expect(find.byKey(_forward), findsNothing);
    expect(fake.previewed, isEmpty);
  });

  testWidgets('renders a forwarded message without source attribution', (
    tester,
  ) async {
    final source = MessageOutput.fromJson({
      ...first.toJson(),
      'forwarded': true,
      'source_chat_id': 'unavailable-source-sentinel',
      'source_sender_id': 'unavailable-author-sentinel',
    });
    await openChat(tester, _Forward(), source: source);
    expect(
      find.byKey(ValueKey('chat-forwarded-${source.clientId}')),
      findsOneWidget,
    );
    expect(find.text('Forwarded'), findsOneWidget);
    expect(find.textContaining('unavailable-source-sentinel'), findsNothing);
    expect(find.textContaining('unavailable-author-sentinel'), findsNothing);
  });
}

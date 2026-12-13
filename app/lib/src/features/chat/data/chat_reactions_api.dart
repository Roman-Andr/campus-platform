import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart'
    show
        CampusApi,
        ChatMessageReactionsOwnKindChatReactionKind,
        ChatReactionInput,
        ChatReactionKind,
        ChatReactionKindKnown,
        ChatReactionKindValue,
        campusApiProvider;
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';
import '../application/chat_reaction_overlay.dart';

final chatReactionsApiProvider = Provider<ChatReactionsApi>((ref) {
  final storage = ref.watch(authStorageProvider);
  return GeneratedChatReactionsApi(
    ref.watch(campusApiProvider),
    () => storage.current?.sessionIdentity,
  );
});

class GeneratedChatReactionsApi implements ChatReactionsApi {
  GeneratedChatReactionsApi(this._api, this._currentSession);

  final CampusApi _api;
  final Object? Function() _currentSession;

  void _check(Object owner) {
    if (!identical(owner, _currentSession())) {
      throw StateError('Chat reaction session changed');
    }
  }

  Options _private(Object session, {String? key, bool hasBody = false}) =>
      Options(
        extra: {
          ...SessionAccessInterceptor.bindSession(session),
          privateDocumentRequestExtra: PrivateDocumentRequest(
            maxRequestBytes: hasBody ? 64 : 0,
            maxResponseBytes: key == null ? 32 * 1024 : 0,
            deadline: const Duration(seconds: 15),
          ),
        },
        followRedirects: false,
        headers: {
          'Cache-Control': 'no-cache, no-store',
          idempotencyKeyHeader: ?key,
        },
      );

  static ChatReactionChoice? _choice(ChatReactionKind kind) => switch (kind) {
    ChatReactionKindKnown(:final value) => switch (value) {
      ChatReactionKindValue.like => ChatReactionChoice.like,
      ChatReactionKindValue.love => ChatReactionChoice.love,
      ChatReactionKindValue.laugh => ChatReactionChoice.laugh,
      ChatReactionKindValue.wow => ChatReactionChoice.wow,
      ChatReactionKindValue.sad => ChatReactionChoice.sad,
    },
    _ => null,
  };

  @override
  Future<Map<String, ChatReactionSummary>> list(
    String chatId,
    List<String> messageIds,
    Object session,
    CancelToken cancel,
  ) async {
    _check(session);
    final requested = messageIds.toSet();
    if (requested.isEmpty || requested.length > 40) {
      throw ArgumentError('Expected 1–40 chat message IDs');
    }
    final page = await _api.chats.listMessageReactions(
      chatId: chatId,
      messageId: requested.toList(growable: false),
      options: _private(session),
      cancelToken: cancel,
    );
    _check(session);
    return {
      for (final item in page.items)
        if (requested.contains(item.messageId))
          item.messageId: ChatReactionSummary(
            counts: [
              for (final count in item.counts)
                if (count.count > 0)
                  if (_choice(count.kind) case final ChatReactionChoice choice)
                    (choice: choice, count: count.count),
            ],
            own: switch (item.ownKind) {
              ChatMessageReactionsOwnKindChatReactionKind(:final value) =>
                _choice(value),
              _ => null,
            },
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
    _check(session);
    final options = _private(session, key: key, hasBody: choice != null);
    if (choice == null) {
      await _api.chats.removeMessageReaction(
        chatId: chatId,
        messageId: messageId,
        options: options,
        cancelToken: cancel,
      );
    } else {
      final kind = switch (choice) {
        ChatReactionChoice.like => ChatReactionKind.like,
        ChatReactionChoice.love => ChatReactionKind.love,
        ChatReactionChoice.laugh => ChatReactionKind.laugh,
        ChatReactionChoice.wow => ChatReactionKind.wow,
        ChatReactionChoice.sad => ChatReactionKind.sad,
      };
      await _api.chats.putMessageReaction(
        chatId: chatId,
        messageId: messageId,
        body: ChatReactionInput(kind: kind),
        options: options,
        cancelToken: cancel,
      );
    }
    _check(session);
  }
}

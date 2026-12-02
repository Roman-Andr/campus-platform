import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../data/chat_store.dart';
import '../domain/chat.dart';

final chatAccessProvider =
    NotifierProvider<ChatAccess, Map<String, ChatDenial>>(ChatAccess.new);

/// Denials observed in this session. A fresh successful read can restore access.
class ChatAccess extends Notifier<Map<String, ChatDenial>> {
  @override
  Map<String, ChatDenial> build() {
    ref.watch(authStatusProvider.select((status) => status.value));
    return const {};
  }

  Future<void> revoke(String chatId, {String? owner, Object? reason}) async {
    if (state.containsKey(chatId)) return;
    final store = ref.read(chatStoreProvider);
    final storage = ref.read(authStorageProvider);
    state = {...state, chatId: ChatDenial(reason ?? const ChatAccessLost())};
    final namespace = owner ?? await storage.cacheNamespace();
    await store.revokeAccess(namespace, chatId);
  }

  Future<void> revokeCachedGroup(String listingId) async {
    final owner = await ref.read(authStorageProvider).cacheNamespace();
    if (!ref.mounted) return;
    final dialogs = await ref.read(chatStoreProvider).loadDialogs(owner);
    if (!ref.mounted ||
        owner != await ref.read(authStorageProvider).cacheNamespace()) {
      return;
    }
    for (final chat in dialogs) {
      if (chat.listingId == listingId && isGroupChat(chat)) {
        await revoke(chat.id, owner: owner);
        break;
      }
    }
  }

  void confirm(String chatId, ChatDenial? previousDenial) {
    if (previousDenial == null || state[chatId] != previousDenial) return;
    state = {...state}..remove(chatId);
  }
}

class ChatDenial {
  ChatDenial(this.reason);

  final Object reason;
}

class ChatAccessLost implements Exception {
  const ChatAccessLost();
}

bool chatAccessDenied(Object error, {bool membershipCheck = false}) {
  final failure = ApiFailure.from(error);
  if (failure is! ProblemFailure) return false;
  return failure.code == ProblemCode.chatNotFound ||
      (failure.status == 403 && failure.code != ProblemCode.chatForbidden) ||
      (membershipCheck && (failure.status == 403 || failure.status == 404));
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../chat/application/chat_access.dart';
import '../../chat/application/chats.dart' show chatRetry;
import '../../chat/data/chat_api.dart';
import 'notification_settings.dart';

/// Resolve saved mute IDs against the server's active chat memberships.
/// Cached dialogs can outlive access and must never supply rows here.
final mutedChatsProvider = FutureProvider.autoDispose<List<ChatOutput>>((
  ref,
) async {
  final mutedIds = ref.watch(
    notificationSettingsProvider.select((value) {
      final snapshot = value.asData?.value;
      return snapshot == null || snapshot.busy
          ? null
          : snapshot.settings.mutedChatIds;
    }),
  );
  // A loss of access observed elsewhere invalidates this server snapshot.
  ref.watch(chatAccessProvider);
  final api = ref.watch(chatApiProvider);
  final remaining = {...?mutedIds};
  final chats = <ChatOutput>[];
  String? cursor;
  while (remaining.isNotEmpty) {
    final page = await api.listChats(cursor: cursor);
    if (!ref.mounted) return const [];
    chats.addAll(page.items.where((chat) => remaining.remove(chat.id)));
    cursor = page.nextPage;
    if (cursor == null) break;
  }
  return chats;
}, retry: chatRetry);

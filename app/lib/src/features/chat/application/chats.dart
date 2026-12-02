import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show FutureProvider, WidgetRef;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../data/chat_api.dart';
import '../data/chat_store.dart';
import 'chat_access.dart';

part 'chats.g.dart';

// The HTTP transport already retries transient failures. Expected API errors
// must reach the UI immediately, with an explicit retry action.
Duration? chatRetry(int retryCount, Object error) => null;

/// The first page of dialogs and the cursor of the next one.
class ChatDialogsState {
  const ChatDialogsState({this.items = const <ChatOutput>[], this.nextPage});

  final List<ChatOutput> items;
  final String? nextPage;
}

/// Dialogs of the signed-in user, the most recently active first.
///
/// The server list is the source of truth; the last loaded snapshot opens
/// offline. Rows are cached per local session, so another account never
/// sees them.
@Riverpod(keepAlive: true, retry: chatRetry)
class ChatDialogs extends _$ChatDialogs {
  String? _owner;
  ChatStore? _store;
  bool _loadingMore = false;
  int _generation = 0;

  @override
  Future<ChatDialogsState> build() async {
    final generation = ++_generation;
    _owner = null;
    _store = null;
    _loadingMore = false;
    final status = ref.watch(authStatusProvider).value;
    if (status != AuthenticationStatus.authenticated) {
      return const ChatDialogsState();
    }
    final denied = ref.watch(chatAccessProvider);
    final owner = await ref.read(authStorageProvider).cacheNamespace();
    if (!_isGeneration(generation)) return const ChatDialogsState();
    final cache = ref.read(chatStoreProvider);
    final cached = [
      for (final chat in await cache.loadDialogs(owner))
        if (!denied.containsKey(chat.id)) chat,
    ];
    if (!_isGeneration(generation)) return const ChatDialogsState();
    _owner = owner;
    _store = cache;
    final online = ref.watch(networkStatusProvider);
    if (!online) return ChatDialogsState(items: cached);
    try {
      final page = await ref.read(chatApiProvider).listChats();
      if (!_isCurrent(generation, owner)) return const ChatDialogsState();
      await cache.replaceDialogs(owner, page.items);
      if (!_isCurrent(generation, owner)) return const ChatDialogsState();
      return ChatDialogsState(items: page.items, nextPage: page.nextPage);
    } on Object catch (error) {
      if (ApiFailure.from(error) is NetworkFailure &&
          _isCurrent(generation, owner)) {
        return ChatDialogsState(items: cached);
      }
      rethrow;
    }
  }

  /// Reloads the first page, replacing the cached list.
  Future<void> refresh() async {
    final generation = _generation;
    final owner = _owner;
    final cache = _store;
    if (owner == null || cache == null) return;
    final page = await ref.read(chatApiProvider).listChats();
    if (!_isCurrent(generation, owner)) return;
    await cache.replaceDialogs(owner, page.items);
    if (!_isCurrent(generation, owner)) return;
    state = AsyncData(
      ChatDialogsState(items: page.items, nextPage: page.nextPage),
    );
  }

  /// Appends the next page, without repeating a dialog.
  Future<void> more() async {
    final generation = _generation;
    final owner = _owner;
    final cache = _store;
    final current = state.value;
    final cursor = current?.nextPage;
    if (owner == null ||
        cache == null ||
        _loadingMore ||
        current == null ||
        cursor == null) {
      return;
    }
    _loadingMore = true;
    try {
      final page = await ref.read(chatApiProvider).listChats(cursor: cursor);
      if (!_isCurrent(generation, owner)) return;
      final latest = state.value ?? current;
      final byId = <String, ChatOutput>{
        for (final chat in [...latest.items, ...page.items]) chat.id: chat,
      };
      final items = byId.values.toList()
        ..sort((a, b) {
          final byTime = b.updatedAt.compareTo(a.updatedAt);
          return byTime != 0 ? byTime : a.id.compareTo(b.id);
        });
      await cache.upsertDialogs(owner, page.items);
      if (!_isCurrent(generation, owner)) return;
      state = AsyncData(
        ChatDialogsState(items: items, nextPage: page.nextPage),
      );
    } finally {
      if (_generation == generation) _loadingMore = false;
    }
  }

  bool _isGeneration(int generation) =>
      ref.mounted && _generation == generation;

  bool _isCurrent(int generation, String owner) =>
      _isGeneration(generation) && _owner == owner;
}

/// One dialog of the signed-in user, with the cached copy as an offline
/// fallback. Somebody else's dialog is `404` and never appears here.
@Riverpod(retry: chatRetry)
Future<ChatOutput?> chat(Ref ref, String chatId) async {
  final status = ref.watch(authStatusProvider).value;
  if (status != AuthenticationStatus.authenticated) return null;
  final online = ref.watch(networkStatusProvider);
  final owner = await ref.read(authStorageProvider).cacheNamespace();
  if (!ref.mounted) return null;
  final store = ref.read(chatStoreProvider);
  final previousDenial = ref.read(chatAccessProvider)[chatId];

  Future<ChatOutput?> cachedChat() async {
    final chats = await store.loadDialogs(owner);
    if (!ref.mounted) return null;
    if (ref.read(chatAccessProvider).containsKey(chatId)) {
      throw const ChatAccessLost();
    }
    return chats.where((chat) => chat.id == chatId).firstOrNull;
  }

  if (!online) return cachedChat();
  try {
    final chat = await ref.read(chatApiProvider).readChat(chatId);
    if (!ref.mounted) return null;
    if (ref.read(chatAccessProvider)[chatId] != previousDenial) {
      throw const ChatAccessLost();
    }
    await store.upsertDialogs(owner, [chat]);
    if (!ref.mounted) return null;
    if (ref.read(chatAccessProvider)[chatId] != previousDenial) {
      throw const ChatAccessLost();
    }
    ref.read(chatAccessProvider.notifier).confirm(chatId, previousDenial);
    return chat;
  } on Object catch (error) {
    if (!ref.mounted) return null;
    if (chatAccessDenied(error, membershipCheck: true)) {
      await ref
          .read(chatAccessProvider.notifier)
          .revoke(chatId, owner: owner, reason: error);
    }
    if (ApiFailure.from(error) is NetworkFailure) {
      final cached = await cachedChat();
      if (cached != null) return cached;
    }
    rethrow;
  }
}

/// Creates a dialog from a profile or listing, or returns the stored one.
class ChatStarter {
  ChatStarter(this._ref);

  final Ref _ref;

  Future<ChatOutput> start({
    required String recipientId,
    String? listingId,
  }) async {
    final owner = await _ref.read(authStorageProvider).cacheNamespace();
    final chat = await _ref
        .read(chatApiProvider)
        .createChat(recipientId: recipientId, listingId: listingId);
    // A sign-out or account switch while the request is in flight must not
    // leave the old dialog in the cache of the next local session.
    final current = await _ref.read(authStorageProvider).cacheNamespace();
    if (current != owner) return chat;
    await _ref.read(chatStoreProvider).upsertDialogs(owner, [chat]);
    _ref.invalidate(chatDialogsProvider);
    return chat;
  }
}

@Riverpod(keepAlive: true)
ChatStarter chatStarter(Ref ref) => ChatStarter(ref);

/// A listing group is created by the server. Only the viewer's active
/// dialogs are candidates, including when the match is on a later page.
final listingGroupChatProvider = FutureProvider.autoDispose
    .family<ChatOutput?, (String, ListChatsKind)>((ref, listing) async {
      final status = ref.watch(authStatusProvider).value;
      final online = ref.watch(networkStatusProvider);
      final denied = ref.watch(chatAccessProvider);
      if (status != AuthenticationStatus.authenticated) return null;
      final (listingId, kind) = listing;
      if (!online) {
        final owner = await ref.read(authStorageProvider).cacheNamespace();
        if (!ref.mounted) return null;
        final chats = await ref.read(chatStoreProvider).loadDialogs(owner);
        return chats
            .where(
              (chat) =>
                  chat.listingId == listingId &&
                  chat.kind == kind.toJson() &&
                  !denied.containsKey(chat.id),
            )
            .firstOrNull;
      }
      final api = ref.watch(chatApiProvider);
      String? cursor;
      do {
        final page = await api.listChats(cursor: cursor, kind: kind);
        if (!ref.mounted) return null;
        for (final chat in page.items) {
          if (chat.listingId == listingId && chat.kind == kind.toJson()) {
            return chat;
          }
        }
        cursor = page.nextPage;
      } while (cursor != null);
      return null;
    }, retry: chatRetry);

final chatMembersProvider = FutureProvider.autoDispose
    .family<List<MemberOutput>, String>((ref, chatId) async {
      final api = ref.watch(chatApiProvider);
      final owner = await ref.read(authStorageProvider).cacheNamespace();
      try {
        return await api.listMembers(chatId);
      } on Object catch (error) {
        if (ref.mounted && chatAccessDenied(error, membershipCheck: true)) {
          await ref
              .read(chatAccessProvider.notifier)
              .revoke(chatId, owner: owner, reason: error);
        }
        rethrow;
      }
    }, retry: chatRetry);

/// Hides a locally cancelled group as soon as the server confirms the leave.
void revokeListingGroup(WidgetRef ref, String listingId, ListChatsKind kind) {
  final group = ref.read(listingGroupChatProvider((listingId, kind))).value;
  final access = ref.read(chatAccessProvider.notifier);
  unawaited(
    group == null
        ? access.revokeCachedGroup(listingId)
        : access.revoke(group.id),
  );
}

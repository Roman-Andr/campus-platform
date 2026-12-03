import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show FutureProvider, Provider, ProviderListenableSelect, WidgetRef;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/realtime/personal_wakeups.dart';
import '../../../core/realtime/realtime_models.dart';
import '../../profile/application/my_profile.dart';
import '../data/chat_api.dart';
import '../data/chat_store.dart';
import '../domain/chat.dart';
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
  int _refreshRequest = 0;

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
    final online = ref.watch(networkStatusProvider);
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
    if (!online) return ChatDialogsState(items: cached);
    try {
      final revision = cache.beginDialogRequest();
      final page = await ref.read(chatApiProvider).listChats();
      if (!_isCurrent(generation, owner)) return const ChatDialogsState();
      final items = await cache.replaceDialogs(
        owner,
        page.items,
        revision: revision,
      );
      if (!_isCurrent(generation, owner)) return const ChatDialogsState();
      return ChatDialogsState(items: items, nextPage: page.nextPage);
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
    if (state.isLoading) await future;
    if (!ref.mounted || !ref.read(networkStatusProvider)) return;
    final generation = _generation;
    final owner = _owner;
    final cache = _store;
    if (owner == null || cache == null) return;
    final request = ++_refreshRequest;
    final revision = cache.beginDialogRequest();
    final page = await ref.read(chatApiProvider).listChats();
    if (!_isCurrent(generation, owner) || request != _refreshRequest) return;
    final items = await cache.replaceDialogs(
      owner,
      page.items,
      revision: revision,
    );
    if (!_isCurrent(generation, owner) || request != _refreshRequest) return;
    state = AsyncData(
      ChatDialogsState(
        items: _keepNewerCursors(items),
        nextPage: page.nextPage,
      ),
    );
  }

  /// Updates a loaded dialog without discarding the rest of its page.
  Future<void> syncReadState(String chatId) async {
    final generation = _generation;
    final owner = _owner;
    final cache = _store;
    if (owner == null ||
        cache == null ||
        !(state.value?.items.any((chat) => chat.id == chatId) ?? false)) {
      return;
    }
    final revision = cache.beginDialogRequest();
    try {
      final chat = await ref.read(chatApiProvider).readChat(chatId);
      if (!_isCurrent(generation, owner)) return;
      final saved = await cache.upsertDialogs(owner, [
        chat,
      ], revision: revision);
      if (_isCurrent(generation, owner)) _updateRow(saved.single);
    } on Object catch (error) {
      if (_isCurrent(generation, owner) &&
          chatAccessDenied(error, membershipCheck: true)) {
        await ref
            .read(chatAccessProvider.notifier)
            .revoke(chatId, owner: owner, reason: error);
      }
    }
  }

  void _updateRow(ChatOutput chat) {
    final current = state.value;
    if (current == null) return;
    final items = _keepNewerCursors([
      for (final row in current.items) row.id == chat.id ? chat : row,
    ])..sort(_compareDialogs);
    state = AsyncData(
      ChatDialogsState(items: items, nextPage: current.nextPage),
    );
  }

  static int _compareDialogs(ChatOutput a, ChatOutput b) {
    final byTime = b.updatedAt.compareTo(a.updatedAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  List<ChatOutput> _keepNewerCursors(List<ChatOutput> incoming) {
    final previous = {
      for (final chat in state.value?.items ?? const <ChatOutput>[])
        chat.id: chat.readState,
    };
    return [
      for (final chat in incoming)
        if (previous[chat.id] case final read?
            when read.lastReadSequence >
                (chat.readState?.lastReadSequence ?? -1))
          withChatReadState(chat, read)
        else
          chat,
    ];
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
      final request = _refreshRequest;
      final revision = cache.beginDialogRequest();
      final page = await ref.read(chatApiProvider).listChats(cursor: cursor);
      if (!_isCurrent(generation, owner) || request != _refreshRequest) return;
      final saved = await cache.upsertDialogs(
        owner,
        page.items,
        revision: revision,
      );
      if (!_isCurrent(generation, owner) || request != _refreshRequest) return;
      final latest = state.value ?? current;
      final byId = <String, ChatOutput>{
        for (final chat in [...latest.items, ...saved]) chat.id: chat,
      };
      final items = byId.values.toList()..sort(_compareDialogs);
      state = AsyncData(
        ChatDialogsState(
          items: _keepNewerCursors(items),
          nextPage: page.nextPage,
        ),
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
    final revision = store.beginDialogRequest();
    final chat = await ref.read(chatApiProvider).readChat(chatId);
    if (!ref.mounted) return null;
    if (ref.read(chatAccessProvider)[chatId] != previousDenial) {
      throw const ChatAccessLost();
    }
    final saved = await store.upsertDialogs(owner, [chat], revision: revision);
    if (!ref.mounted) return null;
    if (ref.read(chatAccessProvider)[chatId] != previousDenial) {
      throw const ChatAccessLost();
    }
    ref.read(chatAccessProvider.notifier).confirm(chatId, previousDenial);
    return saved.single;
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
    String? interactionId,
  }) async {
    final owner = await _ref.read(authStorageProvider).cacheNamespace();
    final chat = await _ref
        .read(chatApiProvider)
        .createChat(
          recipientId: recipientId,
          listingId: listingId,
          interactionId: interactionId,
        );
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

/// Both the list and an open dialog use the current account's personal channel.
final chatReadWakeupsProvider = Provider.autoDispose<void>((ref) {
  if (ref.watch(authStatusProvider.select((status) => status.value)) !=
      AuthenticationStatus.authenticated) {
    return;
  }
  final userId = ref.watch(
    myProfileProvider.select((profile) => profile.value?.id),
  );
  if (userId == null) return;
  final wakeups = PersonalWakeups(ref);
  ref.onDispose(() => unawaited(wakeups.stop()));
  Future<void> reload() async {
    if (!ref.mounted) return;
    ref.invalidate(chatProvider);
    if (ref.read(chatDialogsProvider.exists)) {
      try {
        await ref.read(chatDialogsProvider.notifier).refresh();
      } on Object {
        // The list retains its last snapshot and can be refreshed manually.
      }
    }
  }

  var subscribed = false;
  var wasSubscribed = false;
  unawaited(
    wakeups.start(
      reload: reload,
      onStatus: (status) {
        final connected =
            status.phase == RealtimeSubscriptionPhase.subscribed &&
            !status.stale;
        if (connected && !subscribed && wasSubscribed) unawaited(reload());
        subscribed = connected;
        wasSubscribed |= connected;
      },
      onEvent: (event) {
        final data = event.data;
        if (data is! Map<String, Object?>) return;
        final chatId = data['chat_id'];
        if (chatId is! String) return;
        if (data['type'] == 'chat.peer_read') {
          ref.invalidate(chatProvider(chatId));
          return;
        }
        if (data['last_read_sequence'] is! num) return;
        ref.invalidate(chatProvider(chatId));
        if (ref.read(chatDialogsProvider.exists)) {
          unawaited(
            ref.read(chatDialogsProvider.notifier).syncReadState(chatId),
          );
        }
      },
    ),
  );
});

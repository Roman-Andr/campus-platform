import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/api/generated/campus_api.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/campus_shortcuts.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../profile/application/my_profile.dart';
import '../application/chat_access.dart';
import '../application/chats.dart';
import '../domain/chat.dart';
import 'chat_labels.dart';
import 'chat_list_view.dart';
import 'chat_row.dart';

/// The dialogs of the signed-in user, the most recently active first.
class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({this.initialScrollOffset = 0, super.key});

  final double initialScrollOffset;

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  late final _scroll = ScrollController(
    initialScrollOffset: widget.initialScrollOffset,
  );
  bool _loadingMore = false;
  bool _moreFailed = false;
  Object? _refreshError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loadingMore || _moreFailed) return;
    if (_scroll.position.extentAfter > 240) return;
    unawaited(_loadMore());
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final state = ref.read(chatDialogsProvider).value;
    if (state == null || state.nextPage == null) return;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      await ref.read(chatDialogsProvider.notifier).more();
    } on Object {
      if (mounted) setState(() => _moreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _refresh() async {
    try {
      await ref.read(chatDialogsProvider.notifier).refresh();
      if (mounted) {
        setState(() {
          _moreFailed = false;
          _refreshError = null;
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _refreshError = error);
    }
  }

  Future<void> _open(String chatId) async {
    await context.push(
      AppRoutes.chatOf(chatId),
      extra: _scroll.hasClients ? _scroll.offset : null,
    );
    if (mounted) await _refresh();
  }

  bool _hidesContent(Object? error) {
    if (error == null) return false;
    final failure = ApiFailure.from(error);
    return failure is ProblemFailure &&
        (failure.status == 401 ||
            failure.status == 403 ||
            failure.status == 404);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final dialogs = ref.watch(chatDialogsProvider);
    ref.watch(chatReadWakeupsProvider);
    final denials = ref.watch(chatAccessProvider);
    ref.listen(chatDialogsProvider, (previous, next) {
      if (previous?.isLoading == true && next is AsyncData<ChatDialogsState>) {
        setState(() {
          _refreshError = null;
          _moreFailed = false;
        });
      }
    });
    final online = ref.watch(networkStatusProvider);
    final error = dialogs.error ?? _refreshError;
    final state = dialogs.value;
    final hidesContent = _hidesContent(error);
    void openSearch() {
      if (GoRouterState.of(context).uri.path == AppRoutes.chatSearch) return;
      unawaited(
        context.push<void>(
          AppRoutes.chatSearch,
          extra: _scroll.hasClients ? _scroll.offset : null,
        ),
      );
    }

    final Widget body;
    if (error != null && (state == null || hidesContent)) {
      body = ListView(
        padding: CampusSpace.page,
        children: [
          InlineNotice(
            message: chatFailureMessage(l10n, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: dialogs.hasError
                  ? () => ref.invalidate(chatDialogsProvider)
                  : _refresh,
              child: Text(l10n.errorRetry),
            ),
          ),
        ],
      );
    } else if (state == null) {
      body = const Center(
        key: Key('chats-loading'),
        child: CircularProgressIndicator(),
      );
    } else {
      final items = dialogs.isLoading || dialogs.hasError
          ? state.items.where((chat) => !denials.containsKey(chat.id)).toList()
          : state.items;
      final notice = switch (error) {
        _ when online && dialogs.isReloading && items.isNotEmpty =>
          InlineNotice(
            key: const Key('chats-reconnecting'),
            message: l10n.chatsReconnecting,
          ),
        final error? when online => InlineNotice(
          message: chatFailureMessage(l10n, error),
          tone: NoticeTone.error,
          action: TextButton(onPressed: _refresh, child: Text(l10n.errorRetry)),
        ),
        _ when !online && items.isNotEmpty => const SavedDataNotice(
          key: Key('chats-offline-cache'),
          area: 'chat:dialogs',
        ),
        _ => null,
      };
      body = ChatListView(
        rows: [for (final chat in items) _row(chat, user, l10n)],
        scroll: _scroll,
        onSearch: openSearch,
        onRefresh: _refresh,
        onOpen: _open,
        loadingMore: _loadingMore,
        moreFailed: _moreFailed && state.nextPage != null,
        onLoadMore: () => unawaited(_loadMore()),
        notice: notice,
      );
    }

    final titleStyle = Theme.of(context).textTheme.headlineMedium!;
    final titleHeight =
        MediaQuery.textScalerOf(context).scale(titleStyle.fontSize!) *
        (titleStyle.height ?? 1.3);
    return SearchShortcuts(
      onSearch: openSearch,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          foregroundColor: CampusColors.of(context).ink,
          toolbarHeight: math.max(kToolbarHeight, titleHeight + CampusSpace.md),
          title: Text(l10n.chatsTitle, style: titleStyle),
          actions: [
            IconButton(
              key: const Key('chats-assistant'),
              tooltip: l10n.assistantOpen,
              onPressed: () => context.push(AppRoutes.assistant),
              icon: const Icon(Icons.auto_awesome_outlined),
            ),
            if (state == null || hidesContent)
              IconButton(
                key: const Key('chats-search'),
                tooltip: l10n.chatSearchTitle,
                onPressed: openSearch,
                icon: const Icon(Icons.search),
              ),
          ],
        ),
        body: body,
      ),
    );
  }
}

ChatRowData _row(ChatOutput chat, UserOutput? user, AppLocalizations l10n) {
  final last = lastMessageOf(chat);
  final title = chatDisplayName(l10n, chat, user?.id);
  return ChatRowData(
    id: chat.id,
    title: title,
    listing: chatListingContext(chat, title),
    kind: chat.kind,
    preview: switch (last) {
      null => l10n.chatsNoMessages,
      MessageOutput(:final text) when text.trim().isNotEmpty => text,
      MessageOutput(:final photoIds?) when photoIds.isNotEmpty =>
        l10n.chatsPhotoPreview,
      _ => l10n.chatsNoMessages,
    },
    time: last == null ? null : chatTime(last.createdAt, user, l10n),
    // A missing preview can represent empty or unavailable history.
    unreadCount: last == null ? null : chat.readState?.unreadCount,
  );
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/generated/campus_api.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../profile/application/my_profile.dart';
import '../application/chat_search.dart';
import '../domain/chat.dart';
import 'chat_labels.dart';
import 'chat_row.dart';
import 'search_results_view.dart';

/// Full-text search across the dialogs of the signed-in user.
///
/// Every hit carries enough context to open the dialog at the matching
/// message; the chat screen then loads the messages around it. The server
/// rechecks membership on that request, so a revoked dialog ends with the
/// same explicit "chat unavailable" refusal as a direct open.
class ChatSearchScreen extends ConsumerStatefulWidget {
  const ChatSearchScreen({super.key});

  @override
  ConsumerState<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends ConsumerState<ChatSearchScreen> {
  static const _debounce = Duration(milliseconds: 350);

  final _input = TextEditingController();
  final _scroll = ScrollController();
  Timer? _timer;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _timer?.cancel();
    if (value.trim().isEmpty) {
      ref.read(chatSearchProvider.notifier).clear();
      return;
    }
    _timer = Timer(_debounce, () => _search(value));
  }

  void _onSubmitted(String value) {
    _timer?.cancel();
    unawaited(_search(value));
  }

  Future<void> _search(String value) async {
    await ref.read(chatSearchProvider.notifier).search(value);
  }

  void _clear() {
    _timer?.cancel();
    _input.clear();
    ref.read(chatSearchProvider.notifier).clear();
  }

  void _onScroll() {
    if (_loadingMore || _scroll.position.extentAfter > 240) return;
    unawaited(_loadMore());
  }

  Future<void> _loadMore({bool retry = false}) async {
    final state = ref.read(chatSearchProvider);
    if (_loadingMore || !state.hasMore || (!retry && state.moreError != null)) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      await ref.read(chatSearchProvider.notifier).more();
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _retryMore() {
    unawaited(_loadMore(retry: true));
  }

  void _open(ChatSearchResult result) {
    FocusScope.of(context).unfocus();
    unawaited(
      context.push<void>(
        AppRoutes.chatOf(
          result.chat.id,
          messageSequence: result.message.sequence,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final state = ref.watch(chatSearchProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n.chatSearchTitle,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ),
      body: ValueListenableBuilder(
        valueListenable: _input,
        builder: (context, input, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CampusSpace.md,
                CampusSpace.md,
                CampusSpace.md,
                0,
              ),
              child: TextField(
                key: const Key('chat-search-input'),
                controller: _input,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onChanged,
                onSubmitted: _onSubmitted,
                decoration: InputDecoration(
                  labelText: l10n.chatSearchHint,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: input.text.isEmpty
                      ? null
                      : IconButton(
                          key: const Key('chat-search-clear'),
                          tooltip: l10n.chatSearchClear,
                          onPressed: _clear,
                          icon: const Icon(Icons.clear),
                        ),
                ),
              ),
            ),
            Expanded(child: _body(context, state, user, input.text.trim())),
          ],
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    ChatSearchState state,
    UserOutput? user,
    String draft,
  ) {
    final l10n = context.l10n;
    if (draft.isNotEmpty && draft != state.query) {
      return ListView(
        padding: CampusSpace.page,
        children: [InlineNotice(message: l10n.chatSearchUpdating)],
      );
    }
    final phase = draft.isEmpty ? ChatSearchPhase.idle : state.phase;
    return switch (phase) {
      ChatSearchPhase.idle => ListView(
        padding: CampusSpace.page,
        children: [
          InlineNotice(
            key: const Key('chat-search-prompt'),
            message: l10n.chatSearchPrompt,
          ),
        ],
      ),
      ChatSearchPhase.loading => Center(
        key: const Key('chat-search-loading'),
        child: CircularProgressIndicator(
          semanticsLabel: l10n.chatSearchUpdating,
        ),
      ),
      ChatSearchPhase.error => ListView(
        padding: CampusSpace.page,
        children: [
          InlineNotice(
            key: const Key('chat-search-error'),
            message: chatSearchFailureMessage(l10n, state.error!),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () =>
                  unawaited(ref.read(chatSearchProvider.notifier).retry()),
              child: Text(l10n.errorRetry),
            ),
          ),
        ],
      ),
      ChatSearchPhase.ready when state.results.isEmpty => ListView(
        children: [
          StatePanel(
            key: const Key('chat-search-empty'),
            icon: Icons.search_off,
            title: l10n.chatSearchEmpty(state.query),
            description: l10n.chatSearchAnotherQuery,
          ),
        ],
      ),
      ChatSearchPhase.ready => SearchResultsView(
        key: ValueKey(state.query),
        rows: [for (final result in state.results) _row(result, user, l10n)],
        query: state.query,
        scroll: _scroll,
        hasMore: state.hasMore,
        moreFailed: state.moreError != null,
        loadingMore: _loadingMore,
        onLoadMore: _retryMore,
        onOpen: (index) => _open(state.results[index]),
      ),
    };
  }
}

ChatRowData _row(
  ChatSearchResult result,
  UserOutput? user,
  AppLocalizations l10n,
) {
  final title = chatDisplayName(l10n, result.chat, user?.id);
  final group = isGroupChat(result.chat);
  return ChatRowData(
    id: result.message.id,
    title: title,
    listing: group || result.chat.listingTitle == title
        ? null
        : result.chat.listingTitle,
    preview: result.snippet,
    isGroup: group,
    time: chatTime(result.message.createdAt, user, l10n),
  );
}

import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import 'chat_row.dart';

class SearchResultsView extends StatelessWidget {
  const SearchResultsView({
    required this.rows,
    required this.query,
    required this.scroll,
    required this.onOpen,
    required this.hasMore,
    required this.moreFailed,
    required this.loadingMore,
    required this.onLoadMore,
    super.key,
  });

  final List<ChatRowData> rows;
  final String query;
  final ScrollController scroll;
  final ValueChanged<int> onOpen;
  final bool hasMore;
  final bool moreFailed;
  final bool loadingMore;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final showFooter = hasMore || moreFailed;
    return ListView.separated(
      key: const Key('chat-search-results'),
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: CampusSpace.page,
      itemCount: rows.length + (showFooter ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == rows.length) return _footer(context);
        final row = rows[index];
        return ChatRow(
          key: ValueKey('chat-search-result-${row.id}'),
          data: row,
          query: query,
          onOpen: () => onOpen(index),
        );
      },
      separatorBuilder: (context, index) =>
          const SizedBox(height: CampusSpace.sm),
    );
  }

  Widget _footer(BuildContext context) {
    final l10n = context.l10n;
    if (moreFailed) {
      return InlineNotice(
        key: const Key('chat-search-more-error'),
        message: l10n.chatSearchLoadMoreFailed,
        tone: NoticeTone.error,
        action: TextButton(
          key: const Key('chat-search-more-retry'),
          onPressed: onLoadMore,
          child: Text(l10n.chatMessageRetry),
        ),
      );
    }
    if (loadingMore) {
      return const Center(
        key: Key('chat-search-more-loading'),
        child: CircularProgressIndicator(),
      );
    }
    return Center(
      child: TextButton(
        key: const Key('chat-search-more'),
        onPressed: onLoadMore,
        child: Text(l10n.chatSearchLoadMore),
      ),
    );
  }
}

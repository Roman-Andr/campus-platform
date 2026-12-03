import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import 'chat_row.dart';

class ChatListView extends StatelessWidget {
  const ChatListView({
    required this.rows,
    required this.scroll,
    required this.onSearch,
    required this.onRefresh,
    required this.onOpen,
    required this.loadingMore,
    required this.onLoadMore,
    this.notice,
    this.moreFailed = false,
    this.pinnedAssistant,
    super.key,
  });

  final List<ChatRowData> rows;
  final ScrollController scroll;
  final VoidCallback onSearch;
  final RefreshCallback onRefresh;
  final ValueChanged<String> onOpen;
  final bool loadingMore;
  final bool moreFailed;
  final VoidCallback onLoadMore;
  final Widget? notice;

  /// Reserved for the assistant entry once that feature is available.
  final Widget? pinnedAssistant;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = CampusColors.of(context);
    final searchStyle =
        OutlinedButton.styleFrom(
          backgroundColor: colors.tintedSurface,
          foregroundColor: theme.colorScheme.onSurfaceVariant,
          padding: const EdgeInsets.symmetric(
            horizontal: CampusSpace.md,
            vertical: CampusSpace.sm,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              CampusGeometry.largeControlRadius,
            ),
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? BorderSide(
                    color: colors.ink,
                    width: CampusGeometry.focusWidth,
                  )
                : BorderSide.none,
          ),
        );
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const Key('chats-list'),
        controller: scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              CampusSpace.md,
              CampusSpace.sm,
              CampusSpace.md,
              CampusSpace.md,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: CampusSpace.sm,
                children: [
                  ?notice,
                  OutlinedButton(
                    key: const Key('chats-search'),
                    onPressed: onSearch,
                    style: searchStyle,
                    child: Row(
                      children: [
                        const ExcludeSemantics(child: Icon(Icons.search)),
                        const SizedBox(width: CampusSpace.sm),
                        Expanded(child: Text(l10n.chatSearchTitle)),
                      ],
                    ),
                  ),
                  ?pinnedAssistant,
                  if (rows.isEmpty)
                    StatePanel(
                      key: const Key('chats-empty'),
                      title: l10n.chatsEmptyTitle,
                      description: l10n.chatsEmpty,
                      icon: Icons.chat_bubble_outline,
                    ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
            sliver: SliverList.separated(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                return ChatRow(
                  key: ValueKey('chat-tile-${row.id}'),
                  data: row,
                  onOpen: () => onOpen(row.id),
                );
              },
              separatorBuilder: (context, index) =>
                  const SizedBox(height: CampusSpace.sm),
            ),
          ),
          SliverPadding(
            padding: CampusSpace.page,
            sliver: SliverToBoxAdapter(
              child: moreFailed
                  ? InlineNotice(
                      key: const Key('chats-more-error'),
                      message: l10n.chatLoadMoreFailed,
                      tone: NoticeTone.error,
                      action: TextButton(
                        key: const Key('chats-more-retry'),
                        onPressed: onLoadMore,
                        child: Text(l10n.chatMessageRetry),
                      ),
                    )
                  : loadingMore
                  ? const Center(
                      key: Key('chats-more-loading'),
                      child: CircularProgressIndicator(),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

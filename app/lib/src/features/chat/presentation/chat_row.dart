import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

@immutable
class ChatRowData {
  const ChatRowData({
    required this.id,
    required this.title,
    required this.preview,
    this.isGroup = false,
    this.listing,
    this.time,
    this.unreadCount,
  });

  final String id;
  final String title;
  final String preview;
  final bool isGroup;
  final String? listing;
  final String? time;

  /// Null when the list has no confirmed read state for this row.
  final int? unreadCount;
}

class ChatRow extends StatelessWidget {
  const ChatRow({
    required this.data,
    required this.onOpen,
    this.query = '',
    super.key,
  });

  final ChatRowData data;
  final VoidCallback onOpen;
  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final supporting = theme.textTheme.bodySmall;
    final unread = data.unreadCount;
    final hasUnread = unread != null && unread > 0;
    return Card(
      color: hasUnread
          ? Color.alphaBlend(
              colors.primary.withValues(alpha: 0.10),
              theme.cardTheme.color ?? colors.surfaceContainerLow,
            )
          : null,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: CampusSpace.page,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: data.isGroup
                    ? const CircleAvatar(child: Icon(Icons.groups_outlined))
                    : CampusAvatar(label: data.title),
              ),
              const SizedBox(width: CampusSpace.md),
              Expanded(
                child: Semantics(
                  label: switch (unread) {
                    null => null,
                    0 => context.l10n.chatsNoUnreadMessages,
                    final count => context.l10n.chatsUnreadCount(count),
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: hasUnread ? FontWeight.bold : null,
                        ),
                      ),
                      if (data.listing case final listing?)
                        Text(listing, style: supporting),
                      const SizedBox(height: CampusSpace.xs),
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              _preview(colors),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (hasUnread) ...[
                            const SizedBox(width: CampusSpace.sm),
                            ExcludeSemantics(
                              child: Badge.count(
                                key: const Key('chat-unread-count'),
                                count: unread,
                                largeSize: CampusSpace.lg,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: CampusSpace.xs,
                                ),
                                textStyle: theme.textTheme.labelMedium,
                                backgroundColor: colors.primary,
                                textColor: colors.onPrimary,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (data.time case final time?)
                        Padding(
                          padding: const EdgeInsets.only(top: CampusSpace.xs),
                          child: Text(time, style: supporting),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  TextSpan _preview(ColorScheme colors) {
    if (query.isEmpty) return TextSpan(text: data.preview);
    final matches = RegExp(RegExp.escape(query), caseSensitive: false);
    final highlight = TextStyle(
      backgroundColor: colors.tertiaryContainer,
      color: colors.onTertiaryContainer,
    );

    final spans = <TextSpan>[];
    var start = 0;
    for (final match in matches.allMatches(data.preview)) {
      if (match.start > start) {
        spans.add(TextSpan(text: data.preview.substring(start, match.start)));
      }
      spans.add(TextSpan(text: match[0], style: highlight));
      start = match.end;
    }
    if (start < data.preview.length) {
      spans.add(TextSpan(text: data.preview.substring(start)));
    }
    return TextSpan(children: spans);
  }
}

import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import 'chat_labels.dart';

@immutable
class ChatRowData {
  const ChatRowData({
    required this.id,
    required this.title,
    required this.preview,
    required this.kind,
    this.listing,
    this.time,
    this.unreadCount,
  });

  final String id;
  final String title;
  final String preview;
  final String kind;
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
    final l10n = context.l10n;
    final groupLabel = chatGroupLabel(l10n, data.kind);
    final supporting = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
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
          padding: const EdgeInsets.symmetric(
            horizontal: CampusSpace.sm + CampusSpace.xs,
            vertical: CampusSpace.sm,
          ),
          child: Row(
            children: [
              ExcludeSemantics(
                child: groupLabel != null
                    ? CircleAvatar(child: Icon(chatContextIcon(data.kind)))
                    : CampusAvatar(label: data.title),
              ),
              const SizedBox(width: CampusSpace.sm + CampusSpace.xs),
              Expanded(
                child: Semantics(
                  label: switch (unread) {
                    null => null,
                    0 => l10n.chatsNoUnreadMessages,
                    final count => l10n.chatsUnreadCount(count),
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _heading(
                        theme.textTheme.titleMedium?.copyWith(
                          fontWeight: hasUnread ? FontWeight.bold : null,
                        ),
                        supporting,
                        groupLabel,
                      ),
                      if (data.listing case final listing?)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ExcludeSemantics(
                              child: Icon(
                                chatContextIcon(data.kind),
                                size: CampusSpace.md,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: CampusSpace.xs),
                            Expanded(
                              child: Text(
                                listing,
                                style: supporting,
                                semanticsLabel:
                                    '${l10n.chatListingContext}: $listing',
                              ),
                            ),
                          ],
                        ),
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

  Widget _heading(
    TextStyle? titleStyle,
    TextStyle? timeStyle,
    String? groupLabel,
  ) {
    final title = Text(
      data.title,
      style: titleStyle,
      semanticsLabel: groupLabel == null || groupLabel == data.title
          ? null
          : '$groupLabel, ${data.title}',
    );
    final time = data.time;
    if (time == null) return title;
    return LayoutBuilder(
      builder: (context, constraints) {
        final titleSize = titleStyle?.fontSize ?? 16;
        final scaledTitleSize = MediaQuery.textScalerOf(context)
            .scale(titleSize);
        final timestamp = Text(
          time,
          style: timeStyle,
          textAlign: TextAlign.end,
        );
        // Give words the full column when the title has fewer than nine ems.
        if (scaledTitleSize >= titleSize * 1.5 &&
            constraints.maxWidth < scaledTitleSize * 9) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [title, timestamp],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: title),
            const SizedBox(width: CampusSpace.sm),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth / 3),
              child: timestamp,
            ),
          ],
        );
      },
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

import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';

@immutable
class ChatRowData {
  const ChatRowData({
    required this.id,
    required this.title,
    required this.preview,
    this.isGroup = false,
    this.listing,
    this.time,
    this.unreadCount = 0,
    this.unreadLabel,
  });

  final String id;
  final String title;
  final String preview;
  final bool isGroup;
  final String? listing;
  final String? time;
  final int unreadCount;
  final String? unreadLabel;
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
    final supporting = theme.textTheme.bodySmall;
    return Card(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: data.unreadCount > 0
                            ? FontWeight.bold
                            : null,
                      ),
                    ),
                    if (data.listing case final listing?)
                      Text(listing, style: supporting),
                    const SizedBox(height: CampusSpace.xs),
                    Text.rich(
                      _preview(theme.colorScheme),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (data.time case final time?)
                      Padding(
                        padding: const EdgeInsets.only(top: CampusSpace.xs),
                        child: Text(time, style: supporting),
                      ),
                  ],
                ),
              ),
              if (data.unreadCount > 0) ...[
                const SizedBox(width: CampusSpace.sm),
                Semantics(
                  label: data.unreadLabel,
                  excludeSemantics: data.unreadLabel != null,
                  child: Badge.count(
                    key: const Key('chat-unread-count'),
                    count: data.unreadCount,
                    backgroundColor: theme.colorScheme.primary,
                    textColor: theme.colorScheme.onPrimary,
                  ),
                ),
              ],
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

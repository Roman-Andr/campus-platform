import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

/// A single focusable action with a visible destination and read marker.
class NotificationRow extends StatelessWidget {
  const NotificationRow({
    required this.category,
    required this.message,
    required this.time,
    required this.icon,
    required this.unread,
    this.detail,
    this.action,
    this.onOpen,
    super.key,
  });

  final String category;
  final String message;
  final String time;
  final IconData icon;
  final bool unread;
  final String? detail;
  final String? action;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final type = theme.textTheme;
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
                child: CircleAvatar(
                  backgroundColor: unread
                      ? colors.primaryContainer
                      : colors.surfaceContainerHighest,
                  foregroundColor: unread
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                  child: Icon(icon),
                ),
              ),
              const SizedBox(width: CampusSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CampusSpace.xs,
                  children: [
                    Text(category, style: type.labelMedium),
                    Text(
                      message,
                      style: unread ? type.titleMedium : type.bodyLarge,
                    ),
                    Text(time, style: type.bodySmall),
                    if (detail case final detail?) Text(detail),
                    if (action case final action?)
                      Text(
                        action,
                        style: type.labelLarge?.copyWith(
                          color: onOpen == null
                              ? colors.onSurfaceVariant
                              : colors.primary,
                        ),
                      ),
                  ],
                ),
              ),
              if (unread) ...[
                const SizedBox(width: CampusSpace.sm),
                Semantics(
                  label: context.l10n.notificationsUnread,
                  child: ExcludeSemantics(
                    child: Icon(
                      Icons.circle,
                      size: CampusSpace.sm,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

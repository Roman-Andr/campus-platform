import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';

/// The whole row opens its destination, including the visible action label.
class NotificationRow extends StatelessWidget {
  const NotificationRow({
    required this.category,
    required this.message,
    required this.time,
    required this.icon,
    required this.unread,
    required this.important,
    required this.eventCount,
    this.detail,
    this.action,
    this.onOpen,
    super.key,
  });

  final String category;
  final String? message;
  final String time;
  final IconData icon;
  final bool unread;
  final bool important;
  final int eventCount;
  final String? detail;
  final String? action;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = CampusColors.of(context);
    final type = theme.textTheme;
    final l10n = context.l10n;
    final metadataStyle = type.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final labelColor = onOpen == null
        ? colors.onSurfaceVariant
        : colors.primary;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: important
          ? status.highlightSurface
          : unread
          ? colors.surfaceContainerLow
          : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
        side: important || unread
            ? BorderSide.none
            : BorderSide(color: colors.outlineVariant),
      ),
      child: MergeSemantics(
        child: Semantics(
          button: action != null,
          enabled: action == null ? null : onOpen != null,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.all(CampusSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CampusSpace.sm,
                children: [
                  Semantics(
                    label: important ? l10n.notificationsImportant : null,
                    child: ExcludeSemantics(
                      child: Ink(
                        width: CampusGeometry.target - CampusSpace.sm,
                        height: CampusGeometry.target - CampusSpace.sm,
                        decoration: BoxDecoration(
                          color: important
                              ? status.warning
                              : unread
                              ? colors.primaryContainer
                              : colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(
                            CampusGeometry.controlRadius,
                          ),
                        ),
                        child: Icon(
                          icon,
                          size: CampusSpace.lg,
                          color: important
                              ? status.onWarning
                              : unread
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: CampusSpace.xs,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: CampusSpace.sm,
                          children: [
                            Expanded(
                              child: Text(
                                message ?? category,
                                style: important
                                    ? type.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      )
                                    : unread
                                    ? type.titleSmall
                                    : type.bodyMedium,
                              ),
                            ),
                            if (unread)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: CampusSpace.xs,
                                ),
                                child: Semantics(
                                  label: l10n.notificationsUnread,
                                  child: ExcludeSemantics(
                                    child: Icon(
                                      Icons.circle,
                                      size: CampusSpace.sm,
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: CampusSpace.sm,
                          runSpacing: CampusSpace.xs,
                          children: [
                            if (message != null)
                              Text(category, style: metadataStyle),
                            if (eventCount > 1)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.secondaryContainer,
                                  borderRadius: BorderRadius.circular(
                                    CampusGeometry.controlRadius,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: CampusSpace.sm,
                                  ),
                                  child: Text(
                                    l10n.notificationsGrouped,
                                    style: type.labelMedium?.copyWith(
                                      color: colors.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                              ),
                            Text(time, style: metadataStyle),
                          ],
                        ),
                        if (detail case final detail?)
                          Text(detail, style: metadataStyle),
                        if (action case final action?)
                          if (important)
                            _PrimaryAction(
                              label: action,
                              enabled: onOpen != null,
                            )
                          else
                            Text(
                              action,
                              style: type.labelLarge?.copyWith(
                                color: labelColor,
                              ),
                            ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Paint the affordance on the same material as the row's single InkWell.
class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({required this.label, required this.enabled});

  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Ink(
      decoration: BoxDecoration(
        color: enabled ? colors.primary : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: CampusGeometry.target),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CampusSpace.md,
            vertical: CampusSpace.sm,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: enabled ? colors.onPrimary : colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

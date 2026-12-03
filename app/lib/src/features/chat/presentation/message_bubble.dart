import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';

enum MessageDelivery { waiting, sending, failed, read }

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    required this.id,
    required this.text,
    this.mine = false,
    this.group = false,
    this.sender,
    this.time,
    this.edited = false,
    this.viaAssistant = false,
    this.delivery,
    this.deliveryLabel,
    this.highlighted = false,
    this.quote,
    this.photos,
    this.onActions,
    this.onRetry,
    this.onDiscard,
    super.key,
  });

  final String id;
  final String text;
  final bool mine;
  final bool group;
  final String? sender;
  final String? time;
  final bool edited;
  final bool viaAssistant;
  final MessageDelivery? delivery;
  final String? deliveryLabel;
  final bool highlighted;
  final Widget? quote;
  final Widget? photos;
  final VoidCallback? onActions;
  final VoidCallback? onRetry;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final failed = delivery == MessageDelivery.failed;
    final pending =
        delivery == MessageDelivery.waiting ||
        delivery == MessageDelivery.sending;
    final dark = theme.brightness == Brightness.dark;
    final (background, foreground) = switch ((
      highlighted,
      failed,
      pending,
      mine,
    )) {
      (true, _, _, _) => (colors.tertiaryContainer, colors.onTertiaryContainer),
      (_, true, _, _) => (colors.errorContainer, colors.onErrorContainer),
      (_, _, true, _) => (colors.surfaceContainerHighest, colors.onSurface),
      (_, _, _, true) when dark => (colors.primary, colors.onPrimary),
      (_, _, _, true) when group => (
        CampusColors.of(context).highlightSurface,
        colors.onSurface,
      ),
      (_, _, _, true) => (colors.primaryContainer, colors.onPrimaryContainer),
      _ => (
        Color.alphaBlend(
          colors.primary.withValues(alpha: dark ? 0.12 : 0.05),
          colors.surfaceContainerLow,
        ),
        colors.onSurface,
      ),
    };
    final statusIcon = switch (delivery) {
      MessageDelivery.waiting || MessageDelivery.sending => Icons.schedule,
      MessageDelivery.failed => Icons.error_outline,
      MessageDelivery.read => Icons.done_all,
      null => null,
    };
    final metadata = theme.textTheme.bodySmall?.copyWith(color: foreground);

    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: 0.88,
        alignment: mine
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: Align(
          alignment: mine
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: MouseRegion(
            cursor: onActions == null
                ? MouseCursor.defer
                : SystemMouseCursors.contextMenu,
            child: GestureDetector(
              onLongPress: onActions,
              onSecondaryTap: onActions,
              child: Container(
                key: ValueKey('chat-message-$id'),
                margin: const EdgeInsets.symmetric(vertical: CampusSpace.xs),
                padding: const EdgeInsets.all(CampusSpace.sm),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.cardRadius,
                  ),
                  border: highlighted
                      ? Border.all(
                          color: colors.tertiary,
                          width: CampusGeometry.focusWidth,
                        )
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CampusSpace.xs,
                        children: [
                          if (sender case final name?)
                            Text(
                              name,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color:
                                    !dark && !highlighted && !failed && !pending
                                    ? colors.primary
                                    : foreground,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          if (viaAssistant)
                            Text(l10n.timelineViaAssistant, style: metadata),
                          ?quote,
                          ?photos,
                          if (text.isNotEmpty)
                            SelectableText(
                              text,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: foreground,
                              ),
                            ),
                          Wrap(
                            spacing: CampusSpace.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (time case final label?)
                                Text(label, style: metadata),
                              if (edited)
                                Text(
                                  l10n.chatMessageEdited,
                                  key: ValueKey('chat-edited-$id'),
                                  style: metadata,
                                ),
                              if (deliveryLabel case final label?)
                                Wrap(
                                  spacing: CampusSpace.xs,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (statusIcon != null)
                                      ExcludeSemantics(
                                        child: Icon(
                                          statusIcon,
                                          size: CampusSpace.md,
                                          color: foreground,
                                        ),
                                      ),
                                    Text(
                                      label,
                                      key: ValueKey(
                                        'chat-${failed
                                            ? 'failed'
                                            : pending
                                            ? 'pending'
                                            : 'read'}-$id',
                                      ),
                                      style: metadata,
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          if (failed && (onRetry != null || onDiscard != null))
                            Wrap(
                              spacing: CampusSpace.sm,
                              children: [
                                if (onRetry != null)
                                  OutlinedButton(
                                    key: ValueKey('chat-retry-$id'),
                                    onPressed: onRetry,
                                    child: Text(
                                      l10n.chatMessageRetry,
                                      style: TextStyle(color: foreground),
                                    ),
                                  ),
                                if (onDiscard != null)
                                  TextButton(
                                    key: ValueKey('chat-discard-$id'),
                                    onPressed: onDiscard,
                                    child: Text(
                                      l10n.chatMessageDiscard,
                                      style: TextStyle(color: foreground),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    if (onActions != null)
                      IconButton(
                        key: ValueKey('chat-message-menu-$id'),
                        tooltip: l10n.moreActions,
                        onPressed: onActions,
                        icon: Icon(Icons.more_horiz, color: foreground),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

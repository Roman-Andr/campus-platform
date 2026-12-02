import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

class QuotePreview extends StatelessWidget {
  const QuotePreview({this.text, this.sender, this.onCancel, super.key});

  final String? text;
  final String? sender;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          CampusSpace.sm,
          CampusSpace.xs,
          CampusSpace.xs,
          CampusSpace.xs,
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(Icons.reply, color: colors.onSecondaryContainer),
            ),
            const SizedBox(width: CampusSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sender case final label?)
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                  Text(
                    text ?? l10n.chatQuoteDeleted,
                    key: onCancel == null ? null : const Key('chat-quote-text'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            if (onCancel != null)
              IconButton(
                key: const Key('chat-quote-cancel'),
                tooltip: l10n.chatReplyCancel,
                onPressed: onCancel,
                icon: Icon(Icons.close, color: colors.onSecondaryContainer),
              ),
          ],
        ),
      ),
    );
  }
}

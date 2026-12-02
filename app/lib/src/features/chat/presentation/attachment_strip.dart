import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/photos.dart';
import '../../../core/l10n/l10n.dart';

class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: CampusSpace.sm,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

class ComposerAttachment extends StatelessWidget {
  const ComposerAttachment({
    required this.stage,
    required this.label,
    required this.index,
    required this.onRemove,
    this.preview,
    this.progress,
    this.onRetry,
    super.key,
  });

  final PhotoStage stage;
  final String label;
  final int index;
  final Widget? preview;
  final double? progress;
  final VoidCallback onRemove;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final busy =
        stage == PhotoStage.uploading || stage == PhotoStage.processing;
    return PhotoTile(
      stage: stage,
      label: label,
      preview: Stack(
        fit: StackFit.expand,
        children: [
          ?preview,
          if (busy)
            Center(
              child: CampusMotion.reduced(context) && progress == null
                  ? const Icon(Icons.hourglass_top)
                  : CircularProgressIndicator(value: progress),
            ),
          PositionedDirectional(
            top: CampusSpace.xs,
            end: CampusSpace.xs,
            child: IconButton.filledTonal(
              key: ValueKey('chat-photo-remove-$index'),
              tooltip: l10n.photoRemove,
              onPressed: onRemove,
              icon: const Icon(Icons.close),
            ),
          ),
          if (onRetry != null)
            PositionedDirectional(
              bottom: CampusSpace.xs,
              end: CampusSpace.xs,
              child: IconButton.filled(
                key: ValueKey('chat-photo-retry-$index'),
                tooltip: l10n.chatMessageRetry,
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
              ),
            ),
        ],
      ),
    );
  }
}

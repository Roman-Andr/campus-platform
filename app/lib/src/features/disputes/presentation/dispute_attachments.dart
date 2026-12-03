import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart' show PhotoPlaceholder;
import '../application/disputes.dart';

final disputePhotoImageFactoryProvider =
    Provider<ImageProvider Function(String)>((ref) => NetworkImage.new);

class DisputeAttachments extends StatelessWidget {
  const DisputeAttachments({
    required this.disputeId,
    required this.fileIds,
    super.key,
  });

  final String disputeId;
  final List<String> fileIds;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: CampusSpace.sm,
    runSpacing: CampusSpace.sm,
    children: [
      for (final (index, fileId) in fileIds.indexed)
        OutlinedButton.icon(
          key: ValueKey('dispute-attachment-$index'),
          onPressed: () => showCampusDialog<void>(
            context: context,
            builder: (_) => _AttachmentDialog(
              disputeId: disputeId,
              fileId: fileId,
              title: context.l10n.photoOf(index + 1, fileIds.length),
            ),
          ),
          icon: const Icon(Icons.photo_outlined),
          label: Text(context.l10n.photoOf(index + 1, fileIds.length)),
        ),
    ],
  );
}

class _AttachmentDialog extends ConsumerWidget {
  const _AttachmentDialog({
    required this.disputeId,
    required this.fileId,
    required this.title,
  });

  final String disputeId;
  final String fileId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = disputeAttachmentProvider((disputeId, fileId));
    final result = ref.watch(provider);
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: switch (result) {
        AsyncData(isLoading: false, :final value) => SizedBox(
          width: 360,
          child: AspectRatio(
            aspectRatio: 1,
            child: _DisputePhoto(
              key: ObjectKey(value),
              url: value.url,
              label: title,
            ),
          ),
        ),
        AsyncError(isLoading: false) => Text(l.disputeAttachmentUnavailable),
        _ => const Center(child: CircularProgressIndicator()),
      },
      actions: [
        if (!result.isLoading)
          TextButton(
            onPressed: () => ref.invalidate(provider),
            child: Text(l.errorRetry),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}

class _DisputePhoto extends ConsumerStatefulWidget {
  const _DisputePhoto({required this.url, required this.label, super.key});

  final String url;
  final String label;

  @override
  ConsumerState<_DisputePhoto> createState() => _DisputePhotoState();
}

class _DisputePhotoState extends ConsumerState<_DisputePhoto> {
  // NetworkImage has no disk cache. Drop the decoded or pending entry when
  // the dialog closes or the current grant is replaced.
  late final _image = ref.read(disputePhotoImageFactoryProvider)(widget.url);

  @override
  void dispose() {
    unawaited(_image.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: _image,
    fit: BoxFit.contain,
    semanticLabel: widget.label,
    frameBuilder: (context, child, frame, synchronous) =>
        frame == null && !synchronous ? const PhotoPlaceholder() : child,
    errorBuilder: (context, error, stackTrace) => const PhotoPlaceholder(),
  );
}

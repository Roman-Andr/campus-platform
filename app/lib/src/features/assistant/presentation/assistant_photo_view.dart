import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../data/assistant_photos.dart';

final assistantPhotoImageProvider = Provider<ImageProvider Function(String)>(
  (ref) => NetworkImage.new,
);

class AssistantPhotoView extends ConsumerStatefulWidget {
  const AssistantPhotoView({required this.id, this.onReady, super.key});

  final String id;
  final VoidCallback? onReady;

  @override
  ConsumerState<AssistantPhotoView> createState() => _AssistantPhotoViewState();
}

class _AssistantPhotoViewState extends ConsumerState<AssistantPhotoView> {
  final _cancel = CancelToken();
  ImageProvider? _image;
  bool _rendered = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final photo = await ref
          .read(assistantPhotosProvider)
          .get(widget.id, _cancel);
      if (mounted) {
        final image = ref.read(assistantPhotoImageProvider)(photo.previewUrl);
        setState(() => _image = image);
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    // Assistant images should not use the persistent listing-photo cache.
    unawaited(_image?.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 80,
    child: switch ((_image, _failed)) {
      (final image?, _) => Image(
        image: image,
        fit: BoxFit.cover,
        semanticLabel: context.l10n.assistantPhoto,
        frameBuilder: (context, child, frame, synchronous) {
          if (frame != null || synchronous) {
            if (!_rendered && widget.onReady != null) {
              _rendered = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) widget.onReady?.call();
              });
            }
            return child;
          }
          return const PhotoPlaceholder();
        },
        errorBuilder: (context, error, trace) =>
            const PhotoPlaceholder(icon: Icons.broken_image_outlined),
      ),
      (null, true) => const PhotoPlaceholder(icon: Icons.broken_image_outlined),
      _ => const PhotoPlaceholder(),
    },
  );
}

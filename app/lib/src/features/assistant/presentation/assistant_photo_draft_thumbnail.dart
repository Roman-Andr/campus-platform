import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/photos/photo_image.dart';

/// A draft can be removed or can belong to a signed-out session. Its preview
/// must not leave its bytes in the process-wide Flutter image cache.
class AssistantPhotoDraftThumbnail extends StatefulWidget {
  const AssistantPhotoDraftThumbnail({
    required this.bytes,
    required this.fit,
    this.label,
    super.key,
  });

  final Uint8List bytes;
  final BoxFit fit;
  final String? label;

  @override
  State<AssistantPhotoDraftThumbnail> createState() =>
      _AssistantPhotoDraftThumbnailState();
}

class _AssistantPhotoDraftThumbnailState
    extends State<AssistantPhotoDraftThumbnail> {
  late ImageProvider _image = _provider();

  ImageProvider _provider() =>
      ResizeImage.resizeIfNeeded(96, null, MemoryImage(widget.bytes));

  @override
  void didUpdateWidget(AssistantPhotoDraftThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      unawaited(_image.evict());
      _image = _provider();
    }
  }

  @override
  void dispose() {
    unawaited(_image.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: _image,
    fit: widget.fit,
    semanticLabel: widget.label,
    errorBuilder: (_, _, _) => const PhotoPlaceholder(),
  );
}

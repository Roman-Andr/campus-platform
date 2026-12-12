import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as image;

import '../../../core/photos/photo_upload.dart';

/// Deliberately lower than the attachment service's maximum: an editor works
/// in the foreground on mobile devices and can hold a current and undo image.
const _workingEdge = 1600;
const _editorInputPixels = 16000000;

enum AssistantPhotoOperation { crop, rotateRight, redact }

/// A composer thumbnail and the full editor must both validate the source
/// header before letting Flutter decode any pixels. Unsupported inputs can
/// still be submitted through the original attachment flow without a preview.
bool canDecodeAssistantPhoto(Uint8List bytes, PhotoConfig config) {
  if (bytes.isEmpty || bytes.length > config.maxBytes) return false;
  // Encoded ImageDescriptor dimensions are not available on Flutter Web.
  final maxPixels = math.min(config.maxPixels, _editorInputPixels);
  final decoders = <image.Decoder>[
    image.JpegDecoder(maxPixels: maxPixels),
    image.PngDecoder(maxPixels: maxPixels),
    image.WebPDecoder()..maxPixels = maxPixels,
  ];
  for (final decoder in decoders) {
    if (!decoder.isValidFile(bytes)) continue;
    final info = decoder.startDecode(bytes);
    return info != null &&
        info.width > 0 &&
        info.height > 0 &&
        info.width * info.height <= maxPixels &&
        decoder.numFrames() <= 1;
  }
  return false;
}

Future<ui.Image> decodeAssistantPhoto(
  Uint8List bytes,
  PhotoConfig config,
) async {
  if (!canDecodeAssistantPhoto(bytes, config)) {
    throw const AssistantPhotoEditFailure();
  }
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    if (codec.frameCount != 1) throw const AssistantPhotoEditFailure();
    final decoded = (await codec.getNextFrame()).image;
    try {
      final maxPixels = math.min(config.maxPixels, _editorInputPixels);
      // Also handles EXIF-rotated intrinsic dimensions.
      if (decoded.width * decoded.height > maxPixels) {
        throw const AssistantPhotoEditFailure();
      }
      final edge = math.max(decoded.width, decoded.height);
      final scale = math.min(1.0, _workingEdge / edge);
      final width = math.max(1, (decoded.width * scale).round());
      final height = math.max(1, (decoded.height * scale).round());
      return await _drawOpaque(width, height, (canvas, target) {
        canvas.drawImageRect(
          decoded,
          _bounds(decoded),
          target,
          ui.Paint()..filterQuality = ui.FilterQuality.medium,
        );
      });
    } finally {
      decoded.dispose();
    }
  } finally {
    codec.dispose();
  }
}

ui.Rect _bounds(ui.Image image) =>
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());

/// Snap the outline and rendered result to the same whole pixels. Crop
/// includes only completely selected pixels; masking removes even partly
/// selected pixels so sensitive content does not survive at the edges.
ui.Rect assistantPhotoSelectionPixels(
  ui.Image image,
  ui.Rect normalized, {
  required bool crop,
}) {
  final left = normalized.left.clamp(0.0, 1.0) * image.width;
  final top = normalized.top.clamp(0.0, 1.0) * image.height;
  final right = normalized.right.clamp(0.0, 1.0) * image.width;
  final bottom = normalized.bottom.clamp(0.0, 1.0) * image.height;
  return crop
      ? ui.Rect.fromLTRB(
          left.ceilToDouble(),
          top.ceilToDouble(),
          right.floorToDouble(),
          bottom.floorToDouble(),
        )
      : ui.Rect.fromLTRB(
          left.floorToDouble(),
          top.floorToDouble(),
          right.ceilToDouble(),
          bottom.ceilToDouble(),
        );
}

Future<ui.Image> transformAssistantPhoto(
  ui.Image source,
  AssistantPhotoOperation operation, {
  ui.Rect? selection,
}) async {
  if (operation == AssistantPhotoOperation.rotateRight) {
    return _drawOpaque(source.height, source.width, (canvas, _) {
      canvas.translate(source.height.toDouble(), 0);
      canvas.rotate(math.pi / 2);
      canvas.drawImage(source, ui.Offset.zero, ui.Paint());
    });
  }
  if (selection == null || selection.isEmpty) {
    throw const AssistantPhotoEditFailure();
  }
  final rect = assistantPhotoSelectionPixels(
    source,
    selection,
    crop: operation == AssistantPhotoOperation.crop,
  );
  if (rect.isEmpty) throw const AssistantPhotoEditFailure();
  if (operation == AssistantPhotoOperation.crop) {
    return _drawOpaque(rect.width.toInt(), rect.height.toInt(), (
      canvas,
      target,
    ) {
      canvas.drawImageRect(source, rect, target, ui.Paint());
    });
  }
  return _drawOpaque(source.width, source.height, (canvas, _) {
    canvas.drawImage(source, ui.Offset.zero, ui.Paint());
    canvas.drawRect(
      rect,
      ui.Paint()
        ..color = const ui.Color(0xff000000)
        ..blendMode = ui.BlendMode.src
        ..isAntiAlias = false,
    );
  });
}

Future<ui.Image> _drawOpaque(
  int width,
  int height,
  void Function(ui.Canvas, ui.Rect) draw,
) async {
  final recorder = ui.PictureRecorder();
  final bounds = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  final canvas = ui.Canvas(recorder, bounds)
    ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  draw(canvas, bounds);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// Encode only fresh rendered pixels. PNG preserves exact opaque masks and
/// does not contain the original file, EXIF, XMP, or other input chunks.
Future<Uint8List> encodeAssistantPhoto(ui.Image image, int maxBytes) async {
  final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
  if (encoded == null || encoded.lengthInBytes > maxBytes) {
    throw const AssistantPhotoEditFailure();
  }
  return encoded.buffer.asUint8List(
    encoded.offsetInBytes,
    encoded.lengthInBytes,
  );
}

final class AssistantPhotoEditFailure implements Exception {
  const AssistantPhotoEditFailure();
}

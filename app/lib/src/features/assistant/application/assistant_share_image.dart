import 'dart:typed_data';

/// Basic bridge validation. Android also checks decoder bounds before passing
/// bytes, and the existing photo service validates the actual upload.
final class AssistantSharedImage {
  const AssistantSharedImage._(this.mime, this.bytes);

  final String mime;
  final Uint8List bytes;

  static AssistantSharedImage? read(Object? payload, int limit) {
    if (payload is! Map<Object?, Object?>) return null;
    final mime = payload['mime'];
    final bytes = payload['bytes'];
    if (mime is! String || bytes is! Uint8List) return null;
    if (bytes.length < 16 || bytes.length > limit) return null;
    final matches = switch (mime) {
      'image/jpeg' => _at(bytes, 0, const [0xff, 0xd8, 0xff]),
      'image/png' =>
        _at(bytes, 0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) &&
            _at(bytes, 12, const [0x49, 0x48, 0x44, 0x52]),
      'image/webp' =>
        _at(bytes, 0, const [0x52, 0x49, 0x46, 0x46]) &&
            _at(bytes, 8, const [0x57, 0x45, 0x42, 0x50]) &&
            _at(bytes, 12, const [0x56, 0x50, 0x38]) &&
            const {0x20, 0x4c, 0x58}.contains(bytes[15]),
      _ => false,
    };
    return matches ? AssistantSharedImage._(mime, bytes) : null;
  }
}

bool _at(Uint8List bytes, int offset, List<int> signature) {
  for (var i = 0; i < signature.length; i++) {
    if (bytes[offset + i] != signature[i]) return false;
  }
  return true;
}

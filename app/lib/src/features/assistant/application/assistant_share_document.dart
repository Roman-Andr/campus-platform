import 'dart:typed_data';

const assistantSharedDocumentMaxBytes = 5 * 1024 * 1024;

class AssistantSharedDocumentUnavailable implements Exception {
  const AssistantSharedDocumentUnavailable();
}

/// An opaque, owner-bound native offer; the URI and bytes are not in state.
class AssistantSharedDocumentOffer {
  const AssistantSharedDocumentOffer._(
    this.id,
    this.mime,
    this._read,
    this._discard,
  );

  final String id;
  final String mime;
  final Future<Object?> Function(String id) _read;
  final Future<void> Function(String id) _discard;

  static const _mimes = {
    'application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'text/plain',
  };

  static final _idPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static AssistantSharedDocumentOffer? parse(
    Object? payload, {
    required Future<Object?> Function(String id) read,
    required Future<void> Function(String id) discard,
  }) {
    if (payload is! Map<Object?, Object?> ||
        payload.length != 2 ||
        payload['documentOffer'] is! String ||
        payload['mime'] is! String) {
      return null;
    }
    final id = payload['documentOffer']! as String;
    final mime = payload['mime']! as String;
    if (!_idPattern.hasMatch(id) || !_mimes.contains(mime)) return null;
    return AssistantSharedDocumentOffer._(id, mime, read, discard);
  }

  Future<Uint8List?> read() async {
    final payload = await _read(id);
    if (payload is! Map<Object?, Object?> ||
        payload['mime'] != mime ||
        payload['bytes'] is! Uint8List) {
      return null;
    }
    final bytes = payload['bytes']! as Uint8List;
    return bytes.isEmpty || bytes.length > assistantSharedDocumentMaxBytes
        ? null
        : bytes;
  }

  Future<void> discard() => _discard(id);
}

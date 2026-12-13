import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

typedef ChatDocumentPicker = Future<XFile?> Function(List<XTypeGroup> types);

final chatDocumentPickerProvider = Provider<ChatDocumentPicker>(
  (ref) =>
      (types) => openFile(acceptedTypeGroups: types),
);

enum ChatDocumentProblem { unreadable, tooLarge, unsupported, upload }

enum ChatDocumentPhase { draft, uploading, uploaded, failed }

class ChatDocumentFile {
  ChatDocumentFile._({
    required this.source,
    required this.name,
    required this.mimeType,
    required this.size,
    required this.key,
    required this.contentKey,
  });

  /// Kept in memory for an explicit send; never used as a URL or preview.
  final XFile source;
  final String name;
  final String mimeType;
  final int size;
  final String key;
  final String contentKey;

  Uint8List? _uploadBytes;

  /// Bound the read even if the underlying file changes after picking it.
  /// The exact bytes are retained only for retries of this selected draft.
  Future<Uint8List> bytesForUpload(CancelToken cancel) async {
    if (cancel.isCancelled) throw cancel.cancelError!;
    final existing = _uploadBytes;
    if (existing != null) return existing;
    if (await source.length() != size) {
      throw StateError('Document size changed since selection');
    }
    if (cancel.isCancelled) throw cancel.cancelError!;
    final bytes = BytesBuilder();
    await for (final chunk in source.openRead(0, size)) {
      if (cancel.isCancelled) throw cancel.cancelError!;
      if (bytes.length + chunk.length > size) {
        throw StateError('Document size changed since selection');
      }
      bytes.add(chunk);
    }
    if (cancel.isCancelled) throw cancel.cancelError!;
    if (bytes.length != size || await source.length() != size) {
      throw StateError('Document size changed since selection');
    }
    if (cancel.isCancelled) throw cancel.cancelError!;
    return _uploadBytes ??= bytes.takeBytes().asUnmodifiableView();
  }
}

typedef ChatDocumentUpload = Future<String> Function(
  ChatDocumentFile file,
  CancelToken cancel,
  void Function(int sent, int total) progress,
);

/// One unsent document within one authenticated conversation. The screen
/// must reset/dispose this controller when that conversation or session ends.
class ChatDocumentDraft extends ChangeNotifier {
  ChatDocumentFile? _file;
  ChatDocumentFile? get file => _file;

  String? _uploadedId;
  String? get uploadedId => _uploadedId;

  ChatDocumentPhase _phase = ChatDocumentPhase.draft;
  ChatDocumentPhase get phase => _phase;

  ChatDocumentProblem? _problem;
  ChatDocumentProblem? get problem => _problem;

  double? _progress;
  double? get progress => _progress;

  CancelToken? _upload;
  bool _disposed = false;
  bool _picking = false;
  bool get picking => _picking;
  int _pickerGeneration = 0;

  /// A cancelled picker or unusable replacement leaves the prior draft intact.
  Future<void> pick({
    required ChatDocumentPicker picker,
    required List<XTypeGroup> types,
    required Map<String, String> mimeByExtension,
    required int maxBytes,
  }) async {
    if (_disposed || _picking || _upload != null) return;
    final generation = ++_pickerGeneration;
    _picking = true;
    _problem = null;
    notifyListeners();
    bool current() => !_disposed && generation == _pickerGeneration;
    try {
      final source = await picker(types);
      if (!current() || source == null) return;
      final name = source.name
          .split(RegExp(r'[/\\]'))
          .last
          .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
          .trim();
      final dot = name.lastIndexOf('.');
      final extension = dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
      final mime = mimeByExtension[extension];
      if (mime == null) {
        _problem = ChatDocumentProblem.unsupported;
        return;
      }
      final size = await source.length();
      if (!current()) return;
      if (size <= 0 || size > maxBytes) {
        _problem = size <= 0
            ? ChatDocumentProblem.unreadable
            : ChatDocumentProblem.tooLarge;
        return;
      }
      _file = ChatDocumentFile._(
        source: source,
        name: name,
        mimeType: mime,
        size: size,
        key: const Uuid().v7(),
        contentKey: const Uuid().v7(),
      );
      _uploadedId = null;
      _phase = ChatDocumentPhase.draft;
      _progress = null;
    } on Object {
      if (current()) _problem = ChatDocumentProblem.unreadable;
    } finally {
      if (current()) {
        _picking = false;
        notifyListeners();
      }
    }
  }

  /// Call only after explicit Send/Retry, never from the picker itself.
  /// Retrying the same file preserves its key; a replacement gets a new key.
  Future<String?> upload(ChatDocumentUpload perform) async {
    final chosen = _file;
    if (_disposed || _picking || _upload != null || chosen == null) return null;
    if (_uploadedId != null) return _uploadedId;
    final cancel = _upload = CancelToken();
    _phase = ChatDocumentPhase.uploading;
    _problem = null;
    _progress = null;
    notifyListeners();

    bool current() =>
        !_disposed && identical(_upload, cancel) && !cancel.isCancelled;
    try {
      if (!current()) return null;
      final id = await perform(chosen, cancel, (sent, total) {
        if (!current() || total <= 0) return;
        _progress = (sent / total).clamp(0.0, 1.0).toDouble();
        notifyListeners();
      });
      if (!current()) return null;
      if (id.isEmpty) throw StateError('Empty document upload receipt');
      _uploadedId = id;
      _phase = ChatDocumentPhase.uploaded;
      _progress = 1.0;
      return id;
    } on Object {
      if (current()) {
        _phase = ChatDocumentPhase.failed;
        _problem = ChatDocumentProblem.upload;
        _progress = null;
      }
      return null;
    } finally {
      if (current()) {
        _upload = null;
        notifyListeners();
      }
    }
  }

  void cancelUpload() {
    if (_disposed || _upload == null) return;
    final cancel = _upload;
    _upload = null;
    cancel?.cancel();
    _phase = ChatDocumentPhase.draft;
    _problem = null;
    _progress = null;
    notifyListeners();
  }

  void clear() {
    if (_disposed) return;
    _reset();
    notifyListeners();
  }

  void _reset() {
    _pickerGeneration++;
    _picking = false;
    final cancel = _upload;
    _upload = null;
    cancel?.cancel();
    _file = null;
    _uploadedId = null;
    _phase = ChatDocumentPhase.draft;
    _problem = null;
    _progress = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    super.dispose();
  }
}

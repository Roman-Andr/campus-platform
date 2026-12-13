import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../data/chat_voice_wire_client.dart';

/// One in-memory delivery draft for an exact foreground chat and session.
/// The composer creates this without I/O, calls [submit] only on Send or
/// Retry, and calls [close] synchronously when its scope becomes inactive.
/// This is deliberately independent of the persistent text/photo outbox.
final class ChatVoiceDelivery {
  ChatVoiceDelivery({
    required this._wire,
    required String chatId,
    required Object owner,
    required this._senderId,
    required Uint8List pcm,
    required bool Function() isCurrent,
  }) : _isCurrent = isCurrent {
    if (!isCurrent()) throw StateError('Chat voice scope is no longer active');
    const ids = Uuid();
    _clientId = ids.v7();
    _sendKey = ids.v7();
    _upload = _wire.beginUpload(
      chatId: chatId,
      owner: owner,
      pcm: pcm,
      reserveKey: ids.v7(),
      contentKey: ids.v7(),
      discardKey: ids.v7(),
    );
  }

  final ChatVoiceWireClient _wire;
  final String _senderId;
  final bool Function() _isCurrent;
  late final String _clientId;
  late final String _sendKey;
  ChatVoiceUploadAttempt? _upload;
  ChatVoiceSendAttempt? _send;
  CancelToken? _cancel;
  bool _closed = false;

  /// Failure leaves the same live draft eligible for a manual retry.
  /// An ambiguous final POST keeps only the sealed identity, never the PCM.
  Future<MessageOutput> submit({
    void Function(int stagedBytes, int totalBytes)? onProgress,
  }) async {
    if (_cancel != null) throw StateError('A voice delivery is already active');
    _requireCurrent();
    final cancel = CancelToken();
    _cancel = cancel;
    try {
      final upload = _upload;
      if (upload != null) {
        if (upload.receipt == null) {
          await _wire.reserve(upload, cancel);
          _requireCurrent();
        }
        if (upload.receipt?.state != ChatVoiceDraftState.ready) {
          await _wire.put(
            upload,
            cancel,
            onProgress: (staged, total) {
              if (!_closed && _isCurrent() && identical(cancel, _cancel)) {
                onProgress?.call(staged, total);
              }
            },
          );
          _requireCurrent();
        }
        _send = _wire.sealForSend(
          upload: upload,
          senderId: _senderId,
          clientId: _clientId,
          sendKey: _sendKey,
        );
        _upload = null;
      }
      final result = await _wire.send(_send!, cancel);
      _requireCurrent();
      close();
      return result;
    } finally {
      _cancel = null;
    }
  }

  /// Local revocation makes no network request. Server reservation expiry
  /// collects unlinked uploads; an ambiguous delivery is never deleted.
  void close() {
    if (_closed) return;
    _closed = true;
    _cancel?.cancel('Voice delivery scope closed');
    _upload?.close();
    _send?.close();
    _upload = null;
    _send = null;
  }

  void _requireCurrent() {
    if (!_closed && _isCurrent()) return;
    close();
    throw StateError('Chat voice scope is no longer active');
  }
}

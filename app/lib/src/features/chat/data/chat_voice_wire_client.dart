import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';
import '../domain/chat.dart'
    show chatVoiceMaximumFrames, chatVoiceOf, isChatVoiceId;

const chatVoiceSampleRate = 16000;
const chatVoiceFrameBytes = 2;
const chatVoiceMaximumPcmBytes = chatVoiceMaximumFrames * chatVoiceFrameBytes;
const chatVoiceCanonicalHeaderBytes = 44;
const chatVoiceMaximumWaveBytes =
    chatVoiceCanonicalHeaderBytes + chatVoiceMaximumPcmBytes;

enum ChatVoiceDraftState { pending, ready }

typedef ChatVoiceReadSource = ({
  String chatId,
  String messageId,
  String voiceId,
  int frameCount,
});

final class ChatVoiceDraftReceipt {
  const ChatVoiceDraftReceipt._(
    this.id,
    this.sizeBytes,
    this.state,
    this.expiresAt,
  );

  final String id;
  final int sizeBytes;
  final ChatVoiceDraftState state;
  final DateTime expiresAt;
}

/// An in-memory immutable attempt. Retries cannot substitute the reserved ID,
/// keys or body. The server computes the authoritative digest from raw bytes.
final class ChatVoiceUploadAttempt {
  ChatVoiceUploadAttempt._(
    this._transport,
    this._owner,
    this.chatId,
    this._reserveKey,
    this._contentKey,
    this._discardKey,
    this._pcm,
  ) : sizeBytes = _pcm.length;

  final ChatVoiceWireClient _transport;
  final Object _owner;
  final String chatId;
  final String _reserveKey;
  final String _contentKey;
  final String _discardKey;
  final Uint8List _pcm;
  final int sizeBytes;
  ChatVoiceDraftReceipt? _receipt;
  CancelToken? _active;
  bool _closed = false;

  ChatVoiceDraftReceipt? get receipt =>
      !_closed && identical(_owner, _transport._owner()) ? _receipt : null;

  /// Drop local bytes; does not implicitly discard server state. Only explicit
  /// discard can delete a known still-unlinked draft. Server TTL covers loss.
  void close() {
    if (_closed) return;
    _closed = true;
    final active = _active;
    if (active == null) {
      _pcm.fillRange(0, _pcm.length, 0);
    } else {
      active.cancel('Voice draft closed');
    }
  }
}

/// Immutable in-memory send identity, with no audio buffer. Once sealed,
/// retrying delivery may only repeat the exact message request.
final class ChatVoiceSendAttempt {
  ChatVoiceSendAttempt._(
    this._transport,
    this._owner,
    this._chatId,
    this._senderId,
    this._voiceId,
    this._frames,
    this._clientId,
    this._key,
  );

  final ChatVoiceWireClient _transport;
  final Object _owner;
  final String _chatId;
  final String _senderId;
  final String _voiceId;
  final int _frames;
  final String _clientId;
  final String _key;
  CancelToken? _active;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _active?.cancel('Voice send scope closed');
  }
}

/// Only returned after exact authorized message path, typed frame metadata,
/// actual bounded body length and fixed canonical bytes have been checked.
final class ChatVoiceVerifiedWave {
  ChatVoiceVerifiedWave._(this.source, this._bytes, this._available);

  final ChatVoiceReadSource source;
  final Uint8List _bytes;
  final bool Function() _available;
  bool _closed = false;

  int get measuredEnvelopeBytes => _bytes.length;
  int get measuredPayloadBytes => _bytes.length - chatVoiceCanonicalHeaderBytes;

  /// Borrow once for a scoped decoder lease; never persist or open as a file.
  Uint8List get bytesForDecoder {
    if (_closed || !_available()) {
      close();
      throw StateError('Voice playback lease closed');
    }
    return _bytes.asUnmodifiableView();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _bytes.fillRange(0, _bytes.length, 0);
  }
}

final chatVoiceWireClientProvider = Provider<ChatVoiceWireClient>((ref) {
  final storage = ref.watch(authStorageProvider);
  return ChatVoiceWireClient(
    ref.watch(apiDioProvider),
    () => storage.current?.sessionIdentity,
  );
});

/// Explicit private HTTP only. Does not open a player or hardware.
final class ChatVoiceWireClient {
  ChatVoiceWireClient(this._dio, this._owner);

  final Dio _dio;
  final Object? Function() _owner;
  static const _readDeadline = Duration(seconds: 90);
  static const _writeDeadline = Duration(seconds: 120);
  static const _receiptLimit = 16 * 1024;
  static final _instant = RegExp(r'T.*(?:Z|[+-]\d{2}:\d{2})$');

  ChatVoiceUploadAttempt beginUpload({
    required String chatId,
    required Object owner,
    required Uint8List pcm,
    required String reserveKey,
    required String contentKey,
    required String discardKey,
  }) {
    _checkOwner(owner);
    if (pcm.length < chatVoiceFrameBytes ||
        pcm.length > chatVoiceMaximumPcmBytes ||
        pcm.length.isOdd) {
      throw const FormatException('Invalid PCM size');
    }
    _id(chatId);
    _id(reserveKey);
    _id(contentKey);
    _id(discardKey);
    if ({reserveKey, contentKey, discardKey}.length != 3) {
      throw ArgumentError('Voice operations require distinct idempotency keys');
    }
    return ChatVoiceUploadAttempt._(
      this,
      owner,
      chatId,
      reserveKey,
      contentKey,
      discardKey,
      Uint8List.fromList(pcm),
    );
  }

  ChatVoiceSendAttempt sealForSend({
    required ChatVoiceUploadAttempt upload,
    required String senderId,
    required String clientId,
    required String sendKey,
  }) {
    final receipt = upload._receipt;
    if (!identical(upload._transport, this) ||
        upload._closed ||
        upload._active != null ||
        receipt?.state != ChatVoiceDraftState.ready) {
      throw StateError('Voice upload is not ready for delivery');
    }
    _checkOwner(upload._owner);
    _id(senderId);
    _id(clientId);
    _id(sendKey);
    if ({
          sendKey,
          clientId,
          upload._reserveKey,
          upload._contentKey,
          upload._discardKey,
        }.length !=
        5) {
      throw ArgumentError('Voice delivery requires distinct operation IDs');
    }
    final attempt = ChatVoiceSendAttempt._(
      this,
      upload._owner,
      upload.chatId,
      senderId,
      receipt!.id,
      receipt.sizeBytes ~/ chatVoiceFrameBytes,
      clientId,
      sendKey,
    );
    upload.close();
    return attempt;
  }

  Future<MessageOutput> send(
    ChatVoiceSendAttempt attempt,
    CancelToken cancel,
  ) async {
    if (!identical(attempt._transport, this) ||
        attempt._closed ||
        attempt._active != null) {
      throw StateError('Voice delivery is not available');
    }
    _check(attempt._owner, cancel);
    attempt._active = cancel;
    try {
      final response = await _dio.post<Map<String, Object?>>(
        '/api/v1/chats/${attempt._chatId}/messages',
        data: {
          'client_id': attempt._clientId,
          'text': '',
          'voice_id': attempt._voiceId,
        },
        cancelToken: cancel,
        options: _private(
          attempt._owner,
          statuses: const {200, 201},
          key: attempt._key,
          maxRequest: 1024,
        ),
      );
      _check(attempt._owner, cancel);
      final data = response.data;
      if (data == null) throw const FormatException('Missing voice message');
      final message = MessageOutput.fromJson(data);
      final voice = chatVoiceOf(message);
      if (message.chatId != attempt._chatId ||
          message.clientId != attempt._clientId ||
          message.senderId != attempt._senderId ||
          !isChatVoiceId(message.id) ||
          message.sequence < 1 ||
          voice?.id != attempt._voiceId ||
          voice?.frameCount != attempt._frames) {
        throw const FormatException('Voice delivery identity changed');
      }
      return message;
    } finally {
      attempt._active = null;
    }
  }

  Future<ChatVoiceDraftReceipt> reserve(
    ChatVoiceUploadAttempt attempt,
    CancelToken cancel,
  ) => _withUpload(attempt, cancel, () async {
    final response = await _dio.post<Map<String, Object?>>(
      _drafts(attempt.chatId),
      data: {'size_bytes': attempt.sizeBytes},
      cancelToken: cancel,
      options: _private(
        attempt._owner,
        statuses: const {201},
        key: attempt._reserveKey,
        maxRequest: 1024,
      ),
    );
    _check(attempt._owner, cancel);
    return _keepReceipt(
      attempt,
      _readReceipt(response.data, attempt.sizeBytes),
    );
  });

  Future<ChatVoiceDraftReceipt> put(
    ChatVoiceUploadAttempt attempt,
    CancelToken cancel, {
    void Function(int stagedBytes, int totalBytes)? onProgress,
  }) => _withUpload(attempt, cancel, () async {
    final reserved = attempt._receipt;
    if (reserved == null) {
      throw StateError('Voice draft must be reserved first');
    }
    final response = await _dio.put<Map<String, Object?>>(
      '${_drafts(attempt.chatId)}/${_id(reserved.id)}/content',
      data: attempt._pcm.asUnmodifiableView(),
      cancelToken: cancel,
      options: _private(
        attempt._owner,
        statuses: const {200},
        key: attempt._contentKey,
        contentType: 'application/octet-stream',
        maxRequest: attempt.sizeBytes,
        deadline: _writeDeadline,
      ),
      onSendProgress: onProgress == null
          ? null
          : (staged, _) {
              if (!cancel.isCancelled &&
                  !attempt._closed &&
                  identical(attempt._owner, _owner())) {
                // For Fetch this is staging/body progress, not confirmation of upload.
                onProgress(
                  staged.clamp(0, attempt.sizeBytes).toInt(),
                  attempt.sizeBytes,
                );
              }
            },
    );
    _check(attempt._owner, cancel);
    final uploaded = _readReceipt(response.data, attempt.sizeBytes);
    if (uploaded.state != ChatVoiceDraftState.ready) {
      throw const FormatException('Voice upload is not ready');
    }
    return _keepReceipt(attempt, uploaded);
  });

  Future<void> discard(ChatVoiceUploadAttempt attempt, CancelToken cancel) =>
      _withUpload(attempt, cancel, () async {
        final reserved = attempt._receipt;
        if (reserved == null) {
          throw StateError('No reserved voice draft to discard');
        }
        await _dio.delete<void>(
          '${_drafts(attempt.chatId)}/${_id(reserved.id)}',
          cancelToken: cancel,
          options: _private(
            attempt._owner,
            statuses: const {204},
            key: attempt._discardKey,
            maxResponse: 0,
          ),
        );
        _check(attempt._owner, cancel);
        // Revoke locally only after an acknowledged server response.
        attempt._closed = true;
      });

  /// Supply a fresh token for this operation; rejected bodies revoke it.
  Future<ChatVoiceVerifiedWave> download(
    ChatVoiceReadSource source,
    Object owner,
    CancelToken cancel,
  ) async {
    _check(owner, cancel);
    final frames = source.frameCount;
    if (frames < 1 || frames > chatVoiceMaximumFrames) {
      throw const FormatException('Invalid expected voice frame count');
    }
    final size = frames * chatVoiceFrameBytes;
    final length = chatVoiceCanonicalHeaderBytes + size;
    final uri =
        '/api/v1/chats/${_id(source.chatId)}'
        '/messages/${_id(source.messageId)}/voice/${_id(source.voiceId)}/content';
    final elapsed = Stopwatch()..start();
    final response = await _dio.get<ResponseBody>(
      uri,
      cancelToken: cancel,
      options: _private(
        owner,
        statuses: const {200},
        maxResponse: length,
        responseType: ResponseType.stream,
        accepts: 'audio/wav',
      ),
    );
    final body = response.data;
    if (body == null) throw const FormatException('Missing voice body');
    final stream = StreamIterator(body.stream);
    Uint8List? bytes;
    var transferred = false;
    try {
      _check(owner, cancel);
      if (response.headers
              .value(Headers.contentTypeHeader)
              ?.trim()
              .toLowerCase() !=
          'audio/wav') {
        throw const FormatException('Invalid voice response type');
      }
      final declared = response.headers.value(Headers.contentLengthHeader);
      if (int.tryParse(declared ?? '') != length) {
        throw const FormatException('Invalid declared voice size');
      }
      final buffer = bytes = Uint8List(length);
      var received = 0;
      while (true) {
        _check(owner, cancel);
        final remaining = _readDeadline - elapsed.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('Private voice download timed out');
        }
        if (!await stream.moveNext().timeout(remaining)) break;
        _check(owner, cancel);
        final chunk = stream.current;
        if (chunk.length > length - received) {
          throw const FormatException('Voice body exceeds expected size');
        }
        buffer.setRange(received, received + chunk.length, chunk);
        received += chunk.length;
      }
      _check(owner, cancel);
      if (received != length || !_matchesCanonicalHeader(buffer, size)) {
        throw const FormatException('Unexpected canonical voice data');
      }
      transferred = true;
      return ChatVoiceVerifiedWave._(
        source,
        buffer,
        () => !cancel.isCancelled && identical(owner, _owner()),
      );
    } finally {
      // If rejected before the first read, iterator cancellation alone may
      // not start the protected adapter stream. Cancel this operation's token
      // so the transport closes even if no data was consumed.
      if (!transferred) {
        if (!cancel.isCancelled) {
          cancel.cancel('Voice download ended without a lease');
        }
        if (bytes != null) bytes.fillRange(0, bytes.length, 0);
      }
      unawaited(stream.cancel());
    }
  }

  Future<T> _withUpload<T>(
    ChatVoiceUploadAttempt attempt,
    CancelToken cancel,
    Future<T> Function() action,
  ) async {
    if (!identical(attempt._transport, this) ||
        attempt._closed ||
        attempt._active != null) {
      throw StateError('Voice draft is not available');
    }
    _check(attempt._owner, cancel);
    attempt._active = cancel;
    try {
      return await action();
    } finally {
      attempt._active = null;
      if (attempt._closed) {
        attempt._pcm.fillRange(0, attempt._pcm.length, 0);
      }
    }
  }

  ChatVoiceDraftReceipt _keepReceipt(
    ChatVoiceUploadAttempt attempt,
    ChatVoiceDraftReceipt result,
  ) {
    final pinned = attempt._receipt;
    if (pinned != null &&
        (pinned.id != result.id || pinned.expiresAt != result.expiresAt)) {
      throw const FormatException('Voice reservation identity changed');
    }
    if (pinned?.state == ChatVoiceDraftState.ready &&
        result.state == ChatVoiceDraftState.pending) {
      return pinned!;
    }
    return attempt._receipt = result;
  }

  static ChatVoiceDraftReceipt _readReceipt(
    Map<String, Object?>? json,
    int expected,
  ) {
    final id = json?['id'];
    final size = json?['size_bytes'];
    final expiry = json?['expires_at'];
    final state = switch (json?['state']) {
      'pending' => ChatVoiceDraftState.pending,
      'ready' => ChatVoiceDraftState.ready,
      _ => null,
    };
    if (id is! String ||
        !isChatVoiceId(id) ||
        size is! int ||
        size != expected ||
        expiry is! String ||
        !_instant.hasMatch(expiry) ||
        state == null) {
      throw const FormatException('Invalid voice draft receipt');
    }
    return ChatVoiceDraftReceipt._(
      id,
      size,
      state,
      DateTime.parse(expiry).toUtc(),
    );
  }

  Options _private(
    Object owner, {
    required Set<int> statuses,
    String? key,
    String? contentType,
    String accepts = 'application/json',
    int maxRequest = 0,
    int maxResponse = _receiptLimit,
    ResponseType responseType = ResponseType.json,
    Duration deadline = _readDeadline,
  }) => Options(
    extra: {
      securityExtra: const [
        {'HTTPBearer': <String>[]},
      ],
      ...SessionAccessInterceptor.bindSession(owner),
      explicitPrivateRequestExtra: true,
      skipConsentGateExtra: true,
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: maxRequest,
        maxResponseBytes: maxResponse,
        deadline: deadline,
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      'Accept': accepts,
      idempotencyKeyHeader: ?key,
    },
    contentType: contentType,
    responseType: responseType,
    sendTimeout: deadline,
    receiveTimeout: deadline,
    followRedirects: false,
    maxRedirects: 0,
    validateStatus: (code) => statuses.contains(code),
  );

  void _check(Object owner, CancelToken cancel) {
    if (cancel.isCancelled) throw cancel.cancelError!;
    _checkOwner(owner);
  }

  void _checkOwner(Object owner) {
    if (!identical(owner, _owner())) {
      throw StateError('Chat voice session changed');
    }
  }

  static String _drafts(String chat) =>
      '/api/v1/chats/${_id(chat)}/voice-uploads';

  static String _id(String id) {
    if (!isChatVoiceId(id)) {
      throw const FormatException('Invalid chat voice ID');
    }
    return id;
  }

  /// Compare the only expected 44-byte prefix; no general WAV/container parser,
  /// no embedded chunk traversal, metadata extraction or device decoder call.
  static bool _matchesCanonicalHeader(Uint8List body, int payloadBytes) {
    final expected = _chatVoiceWaveHeader(payloadBytes);
    for (var i = 0; i < expected.length; i++) {
      if (body[i] != expected[i]) return false;
    }
    return true;
  }
}

Uint8List _chatVoiceWaveHeader(int payloadBytes) {
  final expected = Uint8List.fromList([
    82, 73, 70, 70, 0, 0, 0, 0, // RIFF + length
    87, 65, 86, 69, 102, 109, 116, 32, // WAVE fmt
    16, 0, 0, 0, 1, 0, 1, 0, // PCM fmt length, PCM, mono
    128, 62, 0, 0, 0, 125, 0, 0, // 16000 Hz, 32000 bytes/s
    2, 0, 16, 0, 100, 97, 116, 97, // block alignment, bits, data
    0, 0, 0, 0, // exact payload length
  ]);
  ByteData.sublistView(expected)
    ..setUint32(4, 36 + payloadBytes, Endian.little)
    ..setUint32(40, payloadBytes, Endian.little);
  return expected;
}

/// Wrap the fixed native local PCM preview in a bounded, in-memory WAV.
Uint8List chatVoiceLocalWave(Uint8List pcm) {
  if (pcm.isEmpty ||
      pcm.length.isOdd ||
      pcm.length > chatVoiceMaximumPcmBytes) {
    throw const FormatException('Invalid voice draft');
  }
  return Uint8List(chatVoiceCanonicalHeaderBytes + pcm.length)
    ..setAll(0, _chatVoiceWaveHeader(pcm.length))
    ..setAll(chatVoiceCanonicalHeaderBytes, pcm);
}

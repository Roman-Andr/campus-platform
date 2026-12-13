import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';
import '../application/chat_document_draft.dart';

const chatDocumentMaxBytes = 10 * 1024 * 1024;
const chatDocumentMaxCount = 3;
const chatDocumentMediaTypes = {'pdf': 'application/pdf', 'txt': 'text/plain'};

List<XTypeGroup> chatDocumentPickerTypes(String label) => [
  XTypeGroup(
    label: label,
    extensions: const ['pdf', 'txt'],
    mimeTypes: chatDocumentMediaTypes.values.toList(growable: false),
    uniformTypeIdentifiers: const ['com.adobe.pdf', 'public.plain-text'],
  ),
];

/// A transport tied to the account that created this conversation draft.
/// Access checks also run at actual dispatch, including automatic HTTP retries.
final chatDocumentTransportProvider = Provider<ChatDocumentTransport>((ref) {
  final storage = ref.watch(authStorageProvider);
  return ChatDocumentTransport(
    ref.watch(apiDioProvider),
    () => storage.current?.sessionIdentity,
  );
});

class ChatDocumentTransport {
  ChatDocumentTransport(this._dio, this._currentOwner);

  final Dio _dio;
  final Object? Function() _currentOwner;

  static const _requestDeadline = Duration(seconds: 30);
  static const _receiptBytes = 16 * 1024;

  String _chat(String chat) => '/api/v1/chats/${_segment(chat)}';

  static String _segment(String value) {
    if (const {'', '.', '..'}.contains(value)) {
      throw ArgumentError('Invalid chat document path segment');
    }
    return Uri.encodeComponent(value);
  }

  void _check(Object owner, CancelToken cancel) {
    if (cancel.isCancelled) throw cancel.cancelError!;
    if (!identical(owner, _currentOwner())) {
      throw StateError('Chat document session changed');
    }
  }

  Options _private(
    Object owner, {
    required int status,
    String? key,
    String? type,
    ResponseType? response,
    int maxRequestBytes = 1024,
    int maxResponseBytes = _receiptBytes,
  }) => Options(
    extra: {
      securityExtra: const [
        {'HTTPBearer': <String>[]},
      ],
      ...SessionAccessInterceptor.bindSession(owner),
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: maxRequestBytes,
        maxResponseBytes: maxResponseBytes,
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      idempotencyKeyHeader: ?key,
    },
    contentType: type,
    responseType: response,
    followRedirects: false,
    validateStatus: (code) => code == status,
  );

  /// Use only from an explicit send/retry. The POST and PUT have distinct
  /// stable keys and a replay always uses the same frozen file bytes.
  Future<String> upload(
    String chat,
    Object owner,
    ChatDocumentFile file,
    CancelToken cancel,
    void Function(int sent, int total) progress, {
    void Function(String id)? onReserved,
  }) async {
    _check(owner, cancel);
    if (file.size > chatDocumentMaxBytes ||
        !chatDocumentMediaTypes.containsValue(file.mimeType)) {
      throw StateError('Unsupported local document selection');
    }
    final bytes = await file.bytesForUpload(cancel);
    _check(owner, cancel);
    final base = '${_chat(chat)}/document-uploads';
    final created = await _dio.post<Map<String, Object?>>(
      base,
      data: {
        'name': file.name,
        'media_type': file.mimeType,
        'size_bytes': file.size,
      },
      cancelToken: cancel,
      options: _private(owner, status: 201, key: file.key),
    );
    _check(owner, cancel);
    final reservation = _receipt(created.data, file);
    onReserved?.call(reservation.id);
    _check(owner, cancel);
    if (reservation.ready) return reservation.id;
    final response = await _dio.put<Map<String, Object?>>(
      '$base/${_segment(reservation.id)}/content',
      data: bytes,
      cancelToken: cancel,
      options: _private(
        owner,
        status: 200,
        key: file.contentKey,
        type: file.mimeType,
        maxRequestBytes: file.size,
      ),
      onSendProgress: progress,
    );
    _check(owner, cancel);
    final uploaded = _receipt(response.data, file);
    if (!uploaded.ready || uploaded.id != reservation.id) {
      throw const FormatException('Unexpected chat document receipt');
    }
    return uploaded.id;
  }

  Future<void> discard(
    String chat,
    String document,
    Object owner,
    CancelToken cancel,
  ) async {
    _check(owner, cancel);
    await _dio.delete<void>(
      '${_chat(chat)}/document-uploads/${_segment(document)}',
      cancelToken: cancel,
      options: _private(
        owner,
        status: 204,
        maxRequestBytes: 0,
        maxResponseBytes: 0,
      ),
    );
    _check(owner, cancel);
  }

  /// Consumers receive bytes, never a URL or a reusable authorization token.
  /// Invoke afresh after each explicit open/save; do not keep a copy in cache.
  Future<Uint8List> download(
    String chat,
    String message,
    String document,
    Object owner,
    CancelToken cancel, {
    required int size,
    required String mediaType,
  }) async {
    _check(owner, cancel);
    if (size <= 0 ||
        size > chatDocumentMaxBytes ||
        !chatDocumentMediaTypes.containsValue(mediaType)) {
      throw const FormatException('Invalid chat document metadata');
    }
    final uri =
        '${_chat(chat)}/messages/${_segment(message)}'
        '/documents/${_segment(document)}';
    final elapsed = Stopwatch()..start();
    final response = await _dio.get<ResponseBody>(
      uri,
      cancelToken: cancel,
      options: _private(
        owner,
        status: 200,
        response: ResponseType.stream,
        maxRequestBytes: 0,
        maxResponseBytes: size,
      ),
    );
    final body = response.data;
    if (body == null) throw const FormatException('Missing chat document body');
    final returnedType = response.headers
        .value(Headers.contentTypeHeader)
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final bytes = BytesBuilder();
    final stream = StreamIterator(body.stream);
    try {
      if (returnedType != mediaType) {
        throw const FormatException('Invalid chat document response');
      }
      while (true) {
        final remaining = _requestDeadline - elapsed.elapsed;
        if (remaining <= Duration.zero) {
          throw TimeoutException('Private document download timed out');
        }
        if (!await stream.moveNext().timeout(remaining)) break;
        _check(owner, cancel);
        final chunk = stream.current;
        if (chunk.length > size - bytes.length) {
          throw const FormatException('Invalid chat document response');
        }
        bytes.add(chunk);
      }
    } finally {
      unawaited(stream.cancel());
    }
    _check(owner, cancel);
    if (bytes.length != size) {
      throw const FormatException('Incomplete chat document response');
    }
    return bytes.takeBytes();
  }

  static ({String id, bool ready}) _receipt(
    Map<String, Object?>? json,
    ChatDocumentFile file,
  ) {
    final id = json?['id'];
    final state = json?['state'];
    if (id is! String ||
        id.isEmpty ||
        json?['media_type'] != file.mimeType ||
        json?['size_bytes'] != file.size ||
        (state != 'pending' && state != 'ready')) {
      throw const FormatException('Invalid chat document receipt');
    }
    return (id: id, ready: state == 'ready');
  }
}

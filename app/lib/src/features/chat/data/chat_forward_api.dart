import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';

typedef ChatForwardSource = ({String chatId, String messageId});
typedef ForwardPreviewSnapshot = ({
  String text,
  String proof,
  DateTime expiresAt,
});
typedef ChatForwardIntent = ({
  String destination,
  ChatForwardSource source,
  String proof,
  String clientId,
  String key,
});

abstract interface class ChatForwardApi {
  Future<PageChatOutput> destinations(
    String? cursor,
    Object owner,
    CancelToken cancel,
  );
  Future<ForwardPreviewSnapshot> preview(
    ChatForwardSource source,
    String destination,
    Object owner,
    CancelToken cancel,
  );
  Future<void> confirm(
    ChatForwardIntent intent,
    Object owner,
    CancelToken cancel,
  );
}

final chatForwardApiProvider = Provider<ChatForwardApi>((ref) {
  final storage = ref.watch(authStorageProvider);
  return HttpChatForwardApi(
    ref.watch(apiDioProvider),
    () => storage.current?.sessionIdentity,
  );
});

class HttpChatForwardApi implements ChatForwardApi {
  HttpChatForwardApi(this._dio, this._owner);

  final Dio _dio;
  final Object? Function() _owner;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  void _checkSession(Object owner, CancelToken cancel) {
    if (cancel.isCancelled) throw cancel.cancelError!;
    if (!identical(owner, _owner())) throw StateError('Chat session changed');
  }

  static String _id(String value) {
    if (!_uuid.hasMatch(value)) throw const FormatException('Invalid chat ID');
    return value;
  }

  static Map<String, String> _source(ChatForwardSource source) => {
    'source_chat_id': _id(source.chatId),
    'source_message_id': _id(source.messageId),
  };

  Options _private(
    Object owner, {
    String? key,
    bool readOnly = false,
    int requestBytes = 0,
    int responseBytes = 64 * 1024,
  }) => Options(
    extra: {
      securityExtra: const [
        {'HTTPBearer': <String>[]},
      ],
      ...SessionAccessInterceptor.bindSession(owner),
      if (key == null || readOnly) readOnlyRequest: true,
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: requestBytes,
        maxResponseBytes: responseBytes,
        deadline: const Duration(seconds: 15),
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      'Accept': 'application/json',
      if (key != null) idempotencyKeyHeader: _id(key),
    },
    responseType: ResponseType.json,
    followRedirects: false,
    validateStatus: (status) =>
        status == 200 || (key != null && !readOnly && status == 201),
  );

  @override
  Future<PageChatOutput> destinations(
    String? cursor,
    Object owner,
    CancelToken cancel,
  ) async {
    _checkSession(owner, cancel);
    if (cursor != null && cursor.length > 512) {
      throw const FormatException('Chat cursor exceeds its bounds');
    }
    final response = await _dio.get<Map<String, Object?>>(
      '/api/v1/chats',
      queryParameters: {'size': 20, 'cursor': ?cursor},
      options: _private(owner, responseBytes: 512 * 1024),
      cancelToken: cancel,
    );
    _checkSession(owner, cancel);
    final page = PageChatOutput.fromJson(response.data!);
    if (page.items.length > 20 || (page.nextPage?.length ?? 0) > 512) {
      throw const FormatException('Chat page exceeds its bounds');
    }
    return page;
  }

  @override
  Future<ForwardPreviewSnapshot> preview(
    ChatForwardSource source,
    String destination,
    Object owner,
    CancelToken cancel,
  ) async {
    _checkSession(owner, cancel);
    final response = await _dio.post<Map<String, Object?>>(
      '/api/v1/chats/${_id(destination)}/forward-preview',
      data: _source(source),
      options: _private(
        owner,
        key: const Uuid().v4(),
        readOnly: true,
        requestBytes: 64 * 1024,
      ),
      cancelToken: cancel,
    );
    _checkSession(owner, cancel);
    final body = response.data!;
    final text = body['text']! as String;
    final proof = body['proof']! as String;
    if (text.trim().isEmpty || proof.isEmpty || proof.length > 4096) {
      throw const FormatException('Invalid forward preview');
    }
    return (
      text: text,
      proof: proof,
      expiresAt: DateTime.parse(body['expires_at']! as String),
    );
  }

  @override
  Future<void> confirm(
    ChatForwardIntent intent,
    Object owner,
    CancelToken cancel,
  ) async {
    _checkSession(owner, cancel);
    final response = await _dio.post<Map<String, Object?>>(
      '/api/v1/chats/${_id(intent.destination)}/forwards',
      data: {
        ..._source(intent.source),
        'proof': intent.proof,
        'client_id': _id(intent.clientId),
      },
      options: _private(owner, key: intent.key, requestBytes: 64 * 1024),
      cancelToken: cancel,
    );
    _checkSession(owner, cancel);
    final body = response.data!;
    if (body['chat_id'] != intent.destination ||
        body['id'] is! String ||
        !_uuid.hasMatch(body['id']! as String) ||
        body['sequence'] is! int ||
        body['sequence']! as int <= 0) {
      throw const FormatException('Invalid forward receipt');
    }
  }
}

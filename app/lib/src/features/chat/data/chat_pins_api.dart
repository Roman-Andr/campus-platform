import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';

typedef ChatPin = ({String messageId, int sequence});
typedef ChatPins = ({bool canManage, List<ChatPin> items});

abstract interface class ChatPinsApi {
  Future<ChatPins> list(String chat, Object owner, CancelToken cancel);

  Future<void> setPinned(
    String chat,
    ChatPin pin,
    bool pinned,
    String key,
    Object owner,
    CancelToken cancel,
  );
}

final chatPinsApiProvider = Provider<ChatPinsApi>((ref) {
  final storage = ref.watch(authStorageProvider);
  return HttpChatPinsApi(
    ref.watch(apiDioProvider),
    () => storage.current?.sessionIdentity,
  );
});

class HttpChatPinsApi implements ChatPinsApi {
  HttpChatPinsApi(this._dio, this._owner);

  final Dio _dio;
  final Object? Function() _owner;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  String _id(String value) {
    if (!_uuid.hasMatch(value)) throw const FormatException('Invalid chat ID');
    return value;
  }

  void _check(Object owner, CancelToken cancel) {
    if (cancel.isCancelled) throw cancel.cancelError!;
    if (!identical(owner, _owner())) throw StateError('Chat session changed');
  }

  Options _options(Object owner, String method, {String? key}) => Options(
    method: method,
    extra: {
      securityExtra: const [
        {'HTTPBearer': <String>[]},
      ],
      ...SessionAccessInterceptor.bindSession(owner),
      privateDocumentRequestExtra: const PrivateDocumentRequest(
        maxRequestBytes: 0,
        maxResponseBytes: 16 * 1024,
        deadline: Duration(seconds: 15),
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      'Accept': 'application/json',
      idempotencyKeyHeader: ?key,
    },
    followRedirects: false,
    validateStatus: (status) => status == (key == null ? 200 : 204),
  )..disableRetry = true;

  @override
  Future<ChatPins> list(String chat, Object owner, CancelToken cancel) async {
    _check(owner, cancel);
    final response = await _dio.get<Map<String, Object?>>(
      '/api/v1/chats/${_id(chat)}/pins',
      options: _options(owner, 'GET'),
      cancelToken: cancel,
    );
    _check(owner, cancel);
    final data = response.data!;
    final items = data['items']! as List<Object?>;
    if (items.length > 5) throw const FormatException('Too many chat pins');
    final pins = <ChatPin>[];
    final ids = <String>{};
    for (final item in items) {
      final row = item! as Map<String, Object?>;
      final id = _id(row['message_id']! as String);
      final sequence = row['sequence']! as int;
      if (sequence <= 0 || !ids.add(id)) {
        throw const FormatException('Invalid chat pin');
      }
      pins.add((messageId: id, sequence: sequence));
    }
    return (
      canManage: data['can_manage']! as bool,
      items: List<ChatPin>.unmodifiable(pins),
    );
  }

  @override
  Future<void> setPinned(
    String chat,
    ChatPin pin,
    bool pinned,
    String key,
    Object owner,
    CancelToken cancel,
  ) async {
    _check(owner, cancel);
    await _dio.request<void>(
      '/api/v1/chats/${_id(chat)}/pins/${_id(pin.messageId)}',
      options: _options(owner, pinned ? 'PUT' : 'DELETE', key: _id(key)),
      cancelToken: cancel,
    );
    _check(owner, cancel);
  }
}

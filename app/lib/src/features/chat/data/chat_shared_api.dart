import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/private_document_request.dart';
import '../../../core/auth/auth_session.dart';
import '../application/chat_shared_pager.dart';

abstract interface class ChatSharedApi {
  Future<ChatSharedPage> page(
    String chatId,
    ChatSharedKind kind,
    String query,
    String? cursor,
    Object owner,
    CancelToken cancel,
  );

  Future<bool> isSourceVisible(
    ChatSharedItem item,
    Object owner,
    CancelToken cancel,
  );
}

final chatSharedApiProvider = Provider<ChatSharedApi>((ref) {
  final storage = ref.watch(authStorageProvider);
  return HttpChatSharedApi(
    ref.watch(apiDioProvider),
    () => storage.current?.sessionIdentity,
  );
});

/// Uses the same bounded, authenticated, no-redirect transport as private
/// chat documents. This index returns only IDs and inert link labels.
class HttpChatSharedApi implements ChatSharedApi {
  HttpChatSharedApi(this._dio, this._owner);

  final Dio _dio;
  final Object? Function() _owner;

  void _check(Object owner, CancelToken cancel) {
    if (cancel.isCancelled) throw cancel.cancelError!;
    if (!identical(owner, _owner())) throw StateError('Chat session changed');
  }

  String _chat(String id) {
    if (const {'', '.', '..'}.contains(id)) {
      throw ArgumentError('Invalid chat ID');
    }
    return '/api/v1/chats/${Uri.encodeComponent(id)}';
  }

  Options _private(Object owner, int responseCap) => Options(
    extra: {
      securityExtra: const [
        {'HTTPBearer': <String>[]},
      ],
      ...SessionAccessInterceptor.bindSession(owner),
      privateDocumentRequestExtra: PrivateDocumentRequest(
        maxRequestBytes: 0,
        maxResponseBytes: responseCap,
        deadline: const Duration(seconds: 15),
      ),
    },
    headers: {
      'Cache-Control': 'no-cache, no-store',
      'Accept': 'application/json',
    },
    responseType: ResponseType.json,
    followRedirects: false,
    validateStatus: (status) => status == 200,
  );

  @override
  Future<ChatSharedPage> page(
    String chatId,
    ChatSharedKind kind,
    String query,
    String? cursor,
    Object owner,
    CancelToken cancel,
  ) async {
    _check(owner, cancel);
    if (query.runes.length > 500 || (cursor != null && cursor.length > 512)) {
      throw const FormatException('Chat shared request exceeds its bounds');
    }
    final response = await _dio.get<Map<String, Object?>>(
      '${_chat(chatId)}/shared/${kind.name}',
      queryParameters: {
        'size': 20,
        if (query.isNotEmpty) 'q': query,
        'cursor': ?cursor,
      },
      cancelToken: cancel,
      options: _private(owner, 512 * 1024),
    );
    _check(owner, cancel);
    final body = response.data!;
    return ChatSharedPage(
      items: [
        for (final row in (body['items']! as List<Object?>))
          _row(row as Map<String, Object?>, kind),
      ],
      nextPage: body['next_page'] as String?,
    );
  }

  static ChatSharedItem _row(Map<String, Object?> row, ChatSharedKind kind) =>
      ChatSharedItem(
        id: row['message_id']! as String,
        chatId: row['chat_id']! as String,
        messageId: row['message_id']! as String,
        sequence: row['sequence']! as int,
        kind: kind,
        photoIds: _strings(row['photo_ids']),
        linkLabels: _strings(row['link_labels']),
        documents: _documents(row['documents']),
      );

  static List<String> _strings(Object? value) =>
      List<String>.unmodifiable((value! as List<Object?>).cast<String>());

  static List<ChatDocumentOutput> _documents(Object? value) =>
      List<ChatDocumentOutput>.unmodifiable([
        for (final item in (value as List<Object?>? ?? const []))
          ChatDocumentOutput.fromJson(item as Map<String, Object?>),
      ]);

  @override
  Future<bool> isSourceVisible(
    ChatSharedItem item,
    Object owner,
    CancelToken cancel,
  ) async {
    _check(owner, cancel);
    if (item.sequence <= 0) return false;
    final response = await _dio.get<Map<String, Object?>>(
      '${_chat(item.chatId)}/messages',
      queryParameters: {
        'after_sequence': item.sequence - 1,
        'ascending': true,
        'size': 1,
      },
      cancelToken: cancel,
      options: _private(owner, 128 * 1024),
    );
    _check(owner, cancel);
    final page = PageMessageOutput.fromJson(response.data!);
    final row = page.items.firstOrNull;
    if (row == null ||
        row.chatId != item.chatId ||
        row.id != item.messageId ||
        row.sequence != item.sequence) {
      return false;
    }
    // A listed photo may have been removed after the shared page loaded.
    if (item.kind == ChatSharedKind.media) {
      final live = row.photoIds;
      return live != null && item.photoIds.any(live.contains);
    }
    if (item.kind == ChatSharedKind.files) {
      final live = row.documents;
      return live != null &&
          item.documents.any(
            (selected) => live.any(
              (document) =>
                  document.id == selected.id &&
                  document.mediaType == selected.mediaType &&
                  document.sizeBytes == selected.sizeBytes,
            ),
          );
    }
    // The live route shows current message text, not the old match or URL.
    return true;
  }
}

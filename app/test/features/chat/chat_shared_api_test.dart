import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/features/chat/application/chat_shared_pager.dart';
import 'package:campus/src/features/chat/data/chat_shared_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_fixtures.dart';

class _SharedWire implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  Map<String, Object?> body = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'opaque empty-window cursor remains query data, not a destination',
    () async {
      const token = 'https://opaque.invalid/never-request';
      final wire = _SharedWire()
        ..body = {'items': <Object?>[], 'next_page': token};
      final dio = Dio()..httpClientAdapter = wire;
      addTearDown(() => dio.close(force: true));
      final owner = Object();
      final api = HttpChatSharedApi(dio, () => owner);
      final page = await api.page(
        'chat-1',
        ChatSharedKind.links,
        'school',
        null,
        owner,
        CancelToken(),
      );
      expect(page.items, isEmpty);
      expect(page.nextPage, token);
      await api.page(
        'chat-1',
        ChatSharedKind.links,
        'school',
        token,
        owner,
        CancelToken(),
      );
      expect(wire.calls, hasLength(2));
      expect(
        wire.calls.every(
          (req) => req.path == '/api/v1/chats/chat-1/shared/links',
        ),
        isTrue,
      );
      expect(wire.calls.last.queryParameters, {
        'size': 20,
        'q': 'school',
        'cursor': token,
      });
      expect(wire.calls.last.followRedirects, isFalse);
    },
  );

  test(
    'Files shows filename metadata and verifies the live attachment',
    () async {
      final document = {
        'id': 'attached-file',
        'name': 'agenda.pdf',
        'media_type': 'application/pdf',
        'size_bytes': 30,
      };
      final wire = _SharedWire()
        ..body = {
          'items': [
            {
              'chat_id': 'chat-1',
              'message_id': 'source-message',
              'sequence': 7,
              'photo_ids': <Object?>[],
              'link_labels': <Object?>[],
              'documents': [document],
            },
          ],
          'next_page': null,
        };
      final dio = Dio()..httpClientAdapter = wire;
      addTearDown(() => dio.close(force: true));
      final owner = Object();
      final api = HttpChatSharedApi(dio, () => owner);
      final page = await api.page(
        'chat-1',
        ChatSharedKind.files,
        'agenda',
        null,
        owner,
        CancelToken(),
      );
      final item = page.items.single;
      expect(wire.calls.single.path, '/api/v1/chats/chat-1/shared/files');
      expect(wire.calls.single.queryParameters['q'], 'agenda');
      expect(item.documents.single.toJson(), document);
      expect(item.photoIds, isEmpty);
      expect(item.linkLabels, isEmpty);

      void source(List<Map<String, Object?>> documents) {
        wire.body = {
          'items': [
            MessageOutput.fromJson({
              ...messageJson(
                chatId: 'chat-1',
                id: 'source-message',
                sequence: 7,
              ).toJson(),
              'documents': documents,
            }).toJson(),
          ],
          'next_page': null,
        };
      }

      source([document]);
      expect(await api.isSourceVisible(item, owner, CancelToken()), isTrue);
      source([
        {...document, 'id': 'different-file'},
      ]);
      expect(await api.isSourceVisible(item, owner, CancelToken()), isFalse);
      source([]);
      expect(await api.isSourceVisible(item, owner, CancelToken()), isFalse);
      expect(
        wire.calls
            .skip(1)
            .every((r) => r.path == '/api/v1/chats/chat-1/messages'),
        isTrue,
      );
    },
  );

  test(
    'original-message jump refuses deleted, changed or other-chat source',
    () async {
      final wire = _SharedWire();
      final dio = Dio()..httpClientAdapter = wire;
      addTearDown(() => dio.close(force: true));
      final owner = Object();
      final api = HttpChatSharedApi(dio, () => owner);
      const item = ChatSharedItem(
        id: 'same-id',
        chatId: 'chat-1',
        messageId: 'same-id',
        sequence: 7,
        kind: ChatSharedKind.media,
        photoIds: ['first-photo'],
      );

      Future<bool> visible({
        String chat = 'chat-1',
        String id = 'same-id',
        int sequence = 7,
        List<String>? photos = const ['first-photo'],
      }) async {
        wire.body = {
          'items': [
            messageJson(
              chatId: chat,
              id: id,
              sequence: sequence,
              photoIds: photos,
            ).toJson(),
          ],
          'next_page': null,
        };
        return api.isSourceVisible(item, owner, CancelToken());
      }

      expect(await visible(), isTrue);
      expect(await visible(id: 'wrong-id'), isFalse);
      expect(await visible(sequence: 8), isFalse);
      expect(await visible(chat: 'other-chat'), isFalse);
      expect(await visible(photos: const ['replacement']), isFalse);
      wire.body = {'items': <Object?>[], 'next_page': null};
      expect(await api.isSourceVisible(item, owner, CancelToken()), isFalse);
      expect(wire.calls.last.queryParameters, {
        'after_sequence': 6,
        'ascending': true,
        'size': 1,
      });
    },
  );
}

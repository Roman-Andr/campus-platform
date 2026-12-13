import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/features/chat/data/chat_forward_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _Wire implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int status = 200;
  Map<String, Object?> body = {};
  void Function()? beforeResult;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    beforeResult?.call();
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const source = (
    chatId: '11111111-1111-4111-8111-111111111111',
    messageId: '22222222-2222-4222-8222-222222222222',
  );
  const destination = '33333333-3333-4333-8333-333333333333';
  const clientId = '44444444-4444-4444-8444-444444444444';
  const key = '55555555-5555-4555-8555-555555555555';
  const intent = (
    destination: destination,
    source: source,
    proof: 'opaque-proof',
    clientId: clientId,
    key: key,
  );

  test('read-only preview and proof-only bound confirmation', () async {
    final wire = _Wire()
      ..body = {
        'text': 'Only visible text',
        'proof': 'opaque-proof',
        'expires_at': '2099-01-01T00:00:00Z',
      };
    final dio = Dio()..httpClientAdapter = wire;
    dio.interceptors.add(IdempotencyKeyInterceptor(generate: () => 'not-used'));
    addTearDown(dio.close);
    final owner = Object();
    final api = HttpChatForwardApi(dio, () => owner);
    final preview = await api.preview(
      source,
      destination,
      owner,
      CancelToken(),
    );
    expect(preview.text, 'Only visible text');
    expect(
      wire.requests.single.path,
      '/api/v1/chats/$destination/forward-preview',
    );
    final previewKey = wire.requests.single.headers[idempotencyKeyHeader];
    expect(
      previewKey,
      matches(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ),
    );
    expect(wire.requests.single.extra[readOnlyRequest], isTrue);
    expect(wire.requests.single.data, {
      'source_chat_id': source.chatId,
      'source_message_id': source.messageId,
    });
    await api.preview(source, destination, owner, CancelToken());
    expect(wire.requests.last.headers[idempotencyKeyHeader], isNot(previewKey));
    wire
      ..status = 201
      ..body = {'id': source.messageId, 'chat_id': destination, 'sequence': 1};
    await api.confirm(intent, owner, CancelToken());
    wire.status = 200;
    await api.confirm(intent, owner, CancelToken());
    expect(wire.requests.last.path, '/api/v1/chats/$destination/forwards');
    expect(wire.requests.last.headers[idempotencyKeyHeader], key);
    expect(wire.requests.last.data, {
      'source_chat_id': source.chatId,
      'source_message_id': source.messageId,
      'proof': intent.proof,
      'client_id': clientId,
    });
    for (final request in wire.requests) {
      expect(request.followRedirects, isFalse);
      expect(
        request.extra[privateDocumentRequestExtra],
        isA<PrivateDocumentRequest>(),
      );
      expect(request.headers['Cache-Control'], 'no-cache, no-store');
    }
  });

  test('wrong destination or changed owner cannot certify receipt', () async {
    final wire = _Wire()
      ..body = {
        'id': source.messageId,
        'chat_id': source.chatId,
        'sequence': 1,
      };
    final dio = Dio()..httpClientAdapter = wire;
    addTearDown(dio.close);
    final owner = Object();
    var current = owner;
    final api = HttpChatForwardApi(dio, () => current);
    await expectLater(
      api.confirm(intent, owner, CancelToken()),
      throwsFormatException,
    );
    wire
      ..body = {'id': source.messageId, 'chat_id': destination, 'sequence': 1}
      ..beforeResult = () => current = Object();
    await expectLater(
      api.confirm(intent, owner, CancelToken()),
      throwsStateError,
    );
    await expectLater(
      api.confirm(intent, owner, CancelToken()),
      throwsStateError,
    );
    expect(wire.requests, hasLength(2));
  });
}

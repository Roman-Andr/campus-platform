import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/api_config.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/features/chat/application/chat_document_draft.dart';
import 'package:campus/src/features/chat/data/chat_document_transport.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Transport implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final payloads = <List<int>>[];
  late ResponseBody Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final chunks = await requestStream?.toList() ?? <Uint8List>[];
    payloads.add(chunks.expand((chunk) => chunk).toList());
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const base = '/api/v1/chats/chat/document-uploads';
  final owner = Object();
  test('allocation and raw upload retries stay distinct and scoped', () async {
    final fake = _Transport()
      ..respond = (request) => ResponseBody.fromString(
        jsonEncode({
          'id': 'document',
          'name': 'agenda.txt',
          'media_type': 'text/plain',
          'size_bytes': 3,
          'state': request.method == 'POST' ? 'pending' : 'ready',
        }),
        request.method == 'POST' ? 201 : 200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    final dio = Dio()..httpClientAdapter = fake;
    addTearDown(() => dio.close(force: true));
    final transport = ChatDocumentTransport(dio, () => owner);
    final draft = ChatDocumentDraft();
    addTearDown(draft.dispose);
    await draft.pick(
      picker: (_) async => XFile.fromData(
        Uint8List.fromList([65, 66, 67]),
        path: 'agenda.txt',
        name: 'agenda.txt',
      ),
      types: const [],
      mimeByExtension: chatDocumentMediaTypes,
      maxBytes: chatDocumentMaxBytes,
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      expect(
        await transport.upload(
          'chat',
          owner,
          draft.file!,
          CancelToken(),
          (_, _) {},
        ),
        'document',
      );
    }
    expect(fake.requests.map((r) => r.path), [
      base,
      '$base/document/content',
      base,
      '$base/document/content',
    ]);
    expect(fake.requests.map((r) => r.method), ['POST', 'PUT', 'POST', 'PUT']);
    expect(fake.payloads[1], [65, 66, 67]);
    expect(fake.payloads[3], fake.payloads[1]);
    expect(fake.payloads[2], fake.payloads[0]);
    final keys = fake.requests
        .map((r) => r.headers[idempotencyKeyHeader])
        .toList();
    expect(keys.first, isNotNull);
    expect(keys[1], isNot(keys[0]));
    expect(keys.skip(2), keys.take(2));
    expect(
      fake.requests.every(
        (request) =>
            request.extra.containsKey(securityExtra) &&
            !request.followRedirects,
      ),
      isTrue,
    );
  });

  test('cancel uses the authenticated client mutation UUID', () async {
    const token = AuthToken(accessToken: 'synthetic-auth');
    final fake = _Transport()
      ..respond = (_) => ResponseBody.fromString('', 204);
    final dio = createApiDio(
      config: ApiConfig.fromEnvironment(),
      client: const ClientInfo(
        platform: ClientPlatformValue.android,
        version: '0.2.0',
      ),
      language: () => 'en',
      status: ApiStatusInterceptor(
        onReachable: () {},
        onUnreachable: () {},
        onUpdateRequired: (_) {},
      ),
      adapter: fake,
      access: SessionAccessInterceptor(
        currentToken: () => token,
        onBlocked: (_, _) async {},
      ),
      auth: InterceptorsWrapper(
        onRequest: (request, handler) {
          request.headers['Authorization'] = 'Bearer synthetic-auth';
          handler.next(request);
        },
      ),
    );
    addTearDown(() => dio.close(force: true));
    final transport = ChatDocumentTransport(dio, () => token.sessionIdentity);
    await transport.discard(
      'chat',
      'document',
      token.sessionIdentity,
      CancelToken(),
    );
    final request = fake.requests.single;
    expect(request.method, 'DELETE');
    expect(request.path, '$base/document');
    expect(request.followRedirects, isFalse);
    expect(request.headers['Authorization'], 'Bearer synthetic-auth');
    final key = request.headers[idempotencyKeyHeader] as String;
    expect(UuidValue.withValidation(key).version, 7);
    expect(fake.payloads.single, isEmpty);
  });

  test(
    'downloads always request fresh access and reject account changes',
    () async {
      final fake = _Transport()
        ..respond = (_) => ResponseBody.fromString(
          'ABC',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
          },
        );
      final dio = Dio()..httpClientAdapter = fake;
      addTearDown(() => dio.close(force: true));
      Object currentOwner = owner;
      final transport = ChatDocumentTransport(dio, () => currentOwner);
      Future<Uint8List> download() => transport.download(
        'chat',
        'message',
        'document',
        owner,
        CancelToken(),
        size: 3,
        mediaType: 'text/plain',
      );
      expect(await download(), [65, 66, 67]);
      expect(await download(), [65, 66, 67]);
      expect(fake.requests, hasLength(2));
      for (final request in fake.requests) {
        expect(request.method, 'GET');
        expect(
          request.path,
          '/api/v1/chats/chat/messages/message/documents/document',
        );
        expect(request.followRedirects, isFalse);
        expect(request.headers['Cache-Control'], contains('no-store'));
      }
      currentOwner = Object();
      await expectLater(download(), throwsStateError);
      expect(fake.requests, hasLength(2));
    },
  );
}

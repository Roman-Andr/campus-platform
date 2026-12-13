@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/core/api/streaming_adapter_web.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import '../../helpers/fake_api.dart';

@JS('fetch')
external JSFunction get _fetch;
@JS('fetch')
external set _fetch(JSFunction implementation);

const _api = 'https://campus.test';
const _document = '$_api/api/v1/chats/synthetic/document-uploads';
const _limits = PrivateDocumentRequest(
  maxRequestBytes: 32,
  maxResponseBytes: 32,
);

void registerPrivateDocumentBrowserCases() {
  late JSFunction original;
  late FakeHttpAdapter fallback;
  late HttpClientAdapter adapter;

  setUp(() {
    original = _fetch;
    fallback = FakeHttpAdapter()..reply(200, {});
    adapter = streamingAdapter(fallback, Uri.parse(_api));
  });

  tearDown(() {
    adapter.close(force: true);
    _fetch = original;
  });

  RequestOptions options(
    String method, {
    String path = _document,
    PrivateDocumentRequest? limits = _limits,
    ResponseType responseType = ResponseType.json,
  }) => RequestOptions(
    path: path,
    method: method,
    responseType: responseType,
    headers: {'Authorization': 'Bearer synthetic'},
    extra: {privateDocumentRequestExtra: ?limits},
  );

  test(
    'only marked requests use strict fetch with exact method and bytes',
    () async {
      final calls = <(String, List<int>?)>[];
      _fetch = ((JSString target, web.RequestInit init) {
        expect(target.toDart, _document);
        expect(init.redirect, 'error');
        expect(init.credentials, 'omit');
        expect(init.cache, 'no-store');
        expect(
          web.Headers(init.headers).get('authorization'),
          'Bearer synthetic',
        );
        calls.add((init.method, (init.body as JSUint8Array?)?.toDart));
        return Future.value(
          web.Response('{}'.toJS, web.ResponseInit(status: 200)),
        ).toJS;
      }).toJS;

      for (final (method, bytes) in [
        ('POST', utf8.encode('{"name":"x"}')),
        ('PUT', [0, 128, 255]),
        ('DELETE', null),
        ('GET', null),
      ]) {
        final result = await adapter.fetch(
          options(method),
          bytes == null ? null : Stream.value(Uint8List.fromList(bytes)),
          null,
        );
        expect(
          await result.stream.expand((chunk) => chunk).toList(),
          utf8.encode('{}'),
        );
      }
      expect(calls.map((item) => item.$1), ['POST', 'PUT', 'DELETE', 'GET']);
      expect(calls.first.$2, utf8.encode('{"name":"x"}'));
      expect(calls[1].$2, [0, 128, 255]);
      expect(calls[2].$2, isNull);
      expect(calls[3].$2, isNull);
      expect(fallback.sent, isEmpty);
      await adapter.fetch(options('POST', limits: null), null, null);
      expect(fallback.sent, hasLength(1));
    },
  );

  test(
    'wrong origin and rejected redirect fetch never use the fallback',
    () async {
      var calls = 0;
      _fetch = ((JSString target, web.RequestInit init) {
        calls++;
        expect(init.redirect, 'error');
        return Future<web.Response>.error(
          StateError('Synthetic redirect rejection'),
        ).toJS;
      }).toJS;
      await expectLater(
        adapter.fetch(
          options('PUT', path: 'https://other.invalid/doc'),
          null,
          null,
        ),
        throwsA(isA<DioException>()),
      );
      expect(calls, 0);
      await expectLater(
        adapter.fetch(options('POST'), null, null),
        throwsA(isA<DioException>()),
      );
      expect(calls, 1);
      expect(fallback.sent, isEmpty);
    },
  );

  test('limits error body and aborts a stalled response body', () async {
    web.AbortSignal? signal;
    _fetch = ((JSString target, web.RequestInit init) {
      signal = init.signal;
      return Future.value(
        web.Response(
          Uint8List(PrivateDocumentRequest.maxErrorBytes + 1).toJS,
          web.ResponseInit(status: 502),
        ),
      ).toJS;
    }).toJS;
    final oversized = await adapter.fetch(options('GET'), null, null);
    await expectLater(
      oversized.stream.drain<void>(),
      throwsA(isA<DioException>()),
    );
    expect(signal!.aborted, isTrue);

    _fetch = ((JSString target, web.RequestInit init) {
      signal = init.signal;
      return Future.value(
        web.Response(web.ReadableStream(), web.ResponseInit(status: 200)),
      ).toJS;
    }).toJS;
    final stalled = await adapter.fetch(
      options(
        'GET',
        limits: const PrivateDocumentRequest(
          maxRequestBytes: 0,
          maxResponseBytes: 3,
          deadline: Duration(milliseconds: 100),
        ),
      ),
      null,
      null,
    );
    await expectLater(
      stalled.stream.drain<void>(),
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          'type',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );
    expect(signal!.aborted, isTrue);
    expect(fallback.sent, isEmpty);
  });
}

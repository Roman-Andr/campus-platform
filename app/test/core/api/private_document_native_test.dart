@TestOn('vm')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/core/api/streaming_adapter_native.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _Io implements HttpClientAdapter {
  late Future<ResponseBody> Function() response;
  final requests = <RequestOptions>[];
  final bytes = <int>[];
  Future<void>? cancellation;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    cancellation = cancelFuture;
    await for (final chunk
        in requestStream ?? const Stream<Uint8List>.empty()) {
      bytes.addAll(chunk);
    }
    return response();
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Io io;
  late HttpClientAdapter adapter;
  const origin = 'https://campus.test';
  const limits = PrivateDocumentRequest(
    maxRequestBytes: 8,
    maxResponseBytes: 4,
  );
  RequestOptions options({
    PrivateDocumentRequest? marker = limits,
    String method = 'GET',
    String api = origin,
  }) => RequestOptions(
    path: '$api/documents',
    method: method,
    responseType: ResponseType.stream,
    extra: {privateDocumentRequestExtra: ?marker},
  );

  setUp(() {
    io = _Io();
    adapter = streamingAdapter(io, Uri.parse(origin));
  });
  tearDown(() => adapter.close(force: true));

  test(
    'native private PUT forwards raw bounded bytes without redirects',
    () async {
      io.response = () async => ResponseBody.fromBytes([1, 2], 200);
      final raw = Uint8List.fromList([0, 255, 128]);
      final reply = await adapter.fetch(
        options(method: 'PUT'),
        Stream.value(raw),
        null,
      );
      expect(io.bytes, raw);
      expect(io.requests.single.followRedirects, isFalse);
      expect(io.requests.single.maxRedirects, 0);
      expect(await reply.stream.expand((chunk) => chunk).toList(), [1, 2]);

      await expectLater(
        adapter.fetch(options(method: 'PUT'), Stream.value(Uint8List(9)), null),
        throwsA(isA<DioException>()),
      );
      await expectLater(
        adapter.fetch(options(api: 'https://other.invalid'), null, null),
        throwsA(isA<DioException>()),
      );
      expect(io.requests, hasLength(1));

      // Unmarked legacy options retain their adapter behavior.
      await adapter.fetch(options(marker: null), null, null);
      expect(io.requests.last.followRedirects, isTrue);
    },
  );

  test(
    'native rejects redirects and bounds both successful and error bodies',
    () async {
      io.response = () async => ResponseBody.fromBytes([], 307);
      await expectLater(
        adapter.fetch(options(), null, null),
        throwsA(isA<DioException>()),
      );
      for (final (status, size) in [
        (200, limits.maxResponseBytes + 1),
        (503, PrivateDocumentRequest.maxErrorBytes + 1),
      ]) {
        io.response = () async =>
            ResponseBody.fromBytes(Uint8List(size), status);
        final reply = await adapter.fetch(options(), null, null);
        await expectLater(
          reply.stream.drain<void>(),
          throwsA(isA<DioException>()),
        );
        await io.cancellation;
      }
    },
  );

  test(
    'native deadline aborts a stalled non-success body before decoding',
    () async {
      final source = StreamController<Uint8List>();
      addTearDown(() => unawaited(source.close()));
      io.response = () async => ResponseBody(source.stream, 503);
      final reply = await adapter.fetch(
        options(
          marker: const PrivateDocumentRequest(
            maxRequestBytes: 0,
            maxResponseBytes: 4,
            deadline: Duration(milliseconds: 100),
          ),
        ),
        null,
        null,
      );
      await expectLater(
        reply.stream.drain<void>(),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.receiveTimeout,
          ),
        ),
      );
      await io.cancellation;
    },
  );
}

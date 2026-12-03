import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:web/web.dart' as web;

HttpClientAdapter streamingAdapter(HttpClientAdapter fallback) =>
    _FetchStreamingAdapter(fallback);

/// Dio's browser adapter uses XMLHttpRequest, which buffers the entire body.
class _FetchStreamingAdapter implements HttpClientAdapter {
  _FetchStreamingAdapter(this._fallback);

  final HttpClientAdapter _fallback;
  final _requests = <web.AbortController>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.responseType != ResponseType.stream) {
      return _fallback.fetch(options, requestStream, cancelFuture);
    }

    final bytes = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.add(chunk);
      }
    }
    final headers = web.Headers();
    for (final entry in options.headers.entries) {
      headers.set(entry.key, entry.value.toString());
    }
    final controller = web.AbortController();
    _requests.add(controller);
    void abort() {
      if (_requests.remove(controller)) controller.abort();
    }

    unawaited(cancelFuture?.then((_) => abort()));
    try {
      var pending = web.window
          .fetch(
            options.uri.toString().toJS,
            web.RequestInit(
              method: options.method,
              headers: headers,
              body: requestStream == null ? null : bytes.takeBytes().toJS,
              signal: controller.signal,
            ),
          )
          .toDart;
      final timeout = options.connectTimeout;
      if (timeout != null && timeout > Duration.zero) {
        pending = pending.timeout(
          timeout,
          onTimeout: () => throw DioException.connectionTimeout(
            timeout: timeout,
            requestOptions: options,
          ),
        );
      }
      final response = await pending;
      final reader = response.body == null
          ? null
          : web.ReadableStreamDefaultReader(response.body!);
      return ResponseBody(
        _read(reader, controller),
        response.status,
        headers: {
          for (final name in ['content-type', 'retry-after', 'x-request-id'])
            if (response.headers.get(name) case final value?) name: [value],
        },
        onClose: abort,
      );
    } on DioException {
      abort();
      rethrow;
    } on Object catch (error) {
      abort();
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Fetch could not open the stream',
        error: error,
      );
    }
  }

  Stream<Uint8List> _read(
    web.ReadableStreamDefaultReader? reader,
    web.AbortController controller,
  ) async* {
    try {
      if (reader == null) return;
      while (true) {
        final part = _ReadResult(await reader.read().toDart);
        if (part.done) return;
        yield part.value.toDart;
      }
    } finally {
      reader?.releaseLock();
      if (_requests.remove(controller)) controller.abort();
    }
  }

  @override
  void close({bool force = false}) {
    _fallback.close(force: force);
    if (!force) return;
    for (final controller in _requests) {
      controller.abort();
    }
    _requests.clear();
  }
}

extension type _ReadResult(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array get value;
}

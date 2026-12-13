import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:web/web.dart' as web;

import 'private_document_request.dart';

HttpClientAdapter streamingAdapter(HttpClientAdapter fallback, Uri apiBase) =>
    _FetchStreamingAdapter(fallback, apiBase);

/// Dio's browser adapter uses XMLHttpRequest, which buffers the entire body.
class _FetchStreamingAdapter implements HttpClientAdapter {
  _FetchStreamingAdapter(this._fallback, this._apiBase);

  final HttpClientAdapter _fallback;
  final Uri _apiBase;
  final _requests = <web.AbortController>{};
  final _privateRequests = <PrivateDocumentLifetime>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final extra = options.extra[privateDocumentRequestExtra];
    if (options.extra.containsKey(privateDocumentRequestExtra)) {
      if (extra is! PrivateDocumentRequest) {
        throw privateDocumentError(options, 'Invalid private document request');
      }
      return _fetchPrivate(options, requestStream, cancelFuture, extra);
    }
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

  Future<ResponseBody> _fetchPrivate(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
    PrivateDocumentRequest limits,
  ) async {
    final uri = options.uri;
    final method = options.method.toUpperCase();
    if (!matchesDocumentApiOrigin(_apiBase, uri) ||
        !const {'GET', 'POST', 'PUT', 'DELETE'}.contains(method) ||
        (requestStream != null && (method == 'GET' || method == 'DELETE')) ||
        limits.maxRequestBytes < 0 ||
        limits.maxResponseBytes < 0 ||
        limits.deadline <= Duration.zero) {
      throw privateDocumentError(options, 'Invalid private document request');
    }

    late final PrivateDocumentLifetime life;
    final controller = web.AbortController();
    life = PrivateDocumentLifetime(
      options,
      limits.deadline,
      onAbort: () {
        controller.abort();
        _privateRequests.remove(life);
      },
    );
    _privateRequests.add(life);
    void close() => life.abort();

    unawaited(cancelFuture?.then((_) => close()));
    try {
      final bytes = await privateRequestBytes(
        requestStream,
        limits.maxRequestBytes,
        life,
      );
      final headers = web.Headers();
      for (final entry in options.headers.entries) {
        headers.set(entry.key, entry.value.toString());
      }
      life.check();
      final response = await life.wait(
        web.window
            .fetch(
              uri.toString().toJS,
              web.RequestInit(
                method: method,
                body: bytes?.toJS,
                headers: headers,
                signal: controller.signal,
                redirect: 'error',
                cache: 'no-store',
                credentials: 'omit',
                referrerPolicy: 'no-referrer',
              ),
            )
            .toDart,
      );
      if (response.redirected ||
          (response.url.isNotEmpty &&
              !matchesDocumentApiOrigin(
                _apiBase,
                Uri.tryParse(response.url),
              ))) {
        throw privateDocumentError(
          options,
          'Unexpected private document redirect',
        );
      }
      final maxBytes = options.validateStatus(response.status)
          ? limits.maxResponseBytes
          : PrivateDocumentRequest.maxErrorBytes;
      final responseHeaders = {
        for (final name in [
          'content-type',
          'content-length',
          'retry-after',
          'x-request-id',
        ])
          if (response.headers.get(name) case final value?) name: [value],
      };
      final declared = int.tryParse(
        response.headers.get('content-length') ?? '',
      );
      if (declared != null && declared > maxBytes) {
        throw privateDocumentError(
          options,
          'Private document response exceeds limit',
        );
      }
      final reader = response.body == null
          ? null
          : web.ReadableStreamDefaultReader(response.body!);
      return ResponseBody(
        _readPrivate(reader, life, close, maxBytes),
        response.status,
        headers: responseHeaders,
        onClose: close,
      );
    } on DioException {
      close();
      rethrow;
    } on Object {
      close();
      throw privateDocumentError(options, 'Private document Fetch failed');
    }
  }

  static Stream<Uint8List> _readPrivate(
    web.ReadableStreamDefaultReader? reader,
    PrivateDocumentLifetime life,
    void Function() close,
    int maxBytes,
  ) async* {
    try {
      if (reader == null) return;
      var count = 0;
      while (true) {
        final part = _ReadResult(await life.wait(reader.read().toDart));
        if (part.done) return;
        final chunk = part.value.toDart;
        if (chunk.length > maxBytes - count) {
          throw privateDocumentError(
            life.options,
            'Private document response exceeds limit',
          );
        }
        count += chunk.length;
        yield chunk;
      }
    } on DioException {
      rethrow;
    } on Object {
      life.check();
      throw privateDocumentError(
        life.options,
        'Private document response failed',
      );
    } finally {
      close();
      reader?.releaseLock();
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
    for (final request in _privateRequests.toList()) {
      request.abort();
    }
  }
}

extension type _ReadResult(JSObject _) implements JSObject {
  external bool get done;
  external JSUint8Array get value;
}

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'private_document_request.dart';

HttpClientAdapter streamingAdapter(HttpClientAdapter fallback, Uri apiBase) =>
    _PrivateDocumentIoAdapter(fallback, apiBase);

/// Preserves Dio's IO behavior for every unmarked request.
class _PrivateDocumentIoAdapter implements HttpClientAdapter {
  _PrivateDocumentIoAdapter(this._fallback, this._apiBase);

  final HttpClientAdapter _fallback;
  final Uri _apiBase;
  final _privateRequests = <PrivateDocumentLifetime>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!options.extra.containsKey(privateDocumentRequestExtra)) {
      return _fallback.fetch(options, requestStream, cancelFuture);
    }
    final limits = options.extra[privateDocumentRequestExtra];
    final method = options.method.toUpperCase();
    if (limits is! PrivateDocumentRequest ||
        !matchesDocumentApiOrigin(_apiBase, options.uri) ||
        !const {'GET', 'POST', 'PUT', 'DELETE'}.contains(method) ||
        (requestStream != null && (method == 'GET' || method == 'DELETE')) ||
        limits.maxRequestBytes < 0 ||
        limits.maxResponseBytes < 0 ||
        limits.deadline <= Duration.zero) {
      throw privateDocumentError(options, 'Invalid private document request');
    }

    late final PrivateDocumentLifetime life;
    life = PrivateDocumentLifetime(
      options,
      limits.deadline,
      onAbort: () => _privateRequests.remove(life),
    );
    _privateRequests.add(life);
    void close() => life.abort();
    unawaited(cancelFuture?.then((_) => close()));
    try {
      life.check();
      final bytes = await privateRequestBytes(
        requestStream,
        limits.maxRequestBytes,
        life,
      );
      life.check();
      final response = await life.wait(
        _fallback.fetch(
          options.copyWith(followRedirects: false, maxRedirects: 0),
          bytes == null ? null : Stream.value(bytes),
          life.cancelled.future,
        ),
      );
      if (response.isRedirect ||
          (response.redirects?.isNotEmpty ?? false) ||
          (response.statusCode >= 300 && response.statusCode < 400)) {
        throw privateDocumentError(
          options,
          'Unexpected private document redirect',
        );
      }
      final maxBytes = options.validateStatus(response.statusCode)
          ? limits.maxResponseBytes
          : PrivateDocumentRequest.maxErrorBytes;
      final declared = int.tryParse(
        response.headers[Headers.contentLengthHeader]?.firstOrNull ?? '',
      );
      if (declared != null && declared > maxBytes) {
        throw privateDocumentError(
          options,
          'Private document response exceeds limit',
        );
      }
      return ResponseBody(
        _bounded(response.stream, life, maxBytes),
        response.statusCode,
        headers: response.headers,
        statusMessage: response.statusMessage,
        onClose: close,
      )..extra = response.extra;
    } on Object {
      close();
      rethrow;
    }
  }

  static Stream<Uint8List> _bounded(
    Stream<Uint8List> stream,
    PrivateDocumentLifetime life,
    int maxBytes,
  ) async* {
    final iterator = StreamIterator(stream);
    var count = 0;
    try {
      life.check();
      while (await life.wait(iterator.moveNext())) {
        final chunk = iterator.current;
        if (chunk.length > maxBytes - count) {
          throw privateDocumentError(
            life.options,
            'Private document response exceeds limit',
          );
        }
        count += chunk.length;
        yield chunk;
      }
    } finally {
      life.abort();
      unawaited(iterator.cancel());
    }
  }

  @override
  void close({bool force = false}) {
    if (force) {
      for (final request in _privateRequests.toList()) {
        request.abort();
      }
    }
    _fallback.close(force: force);
  }
}

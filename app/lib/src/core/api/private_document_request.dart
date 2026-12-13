import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Opt-in for bounded private chat requests. The browser adapter sends these
/// via Fetch with no redirects; the API client pins their authentication.
const privateDocumentRequestExtra = 'campus.private-document';

/// A private operation whose HTTP request must not be replayed after auth failure.
/// A proactive refresh before the first dispatch remains allowed.
const explicitPrivateRequestExtra = 'campus.explicit-private-request';

final class PrivateDocumentRequest {
  const PrivateDocumentRequest({
    required this.maxRequestBytes,
    required this.maxResponseBytes,
    this.deadline = const Duration(seconds: 30),
  });

  static const maxErrorBytes = 64 * 1024;

  final int maxRequestBytes;
  final int maxResponseBytes;
  final Duration deadline;
}

bool matchesDocumentApiOrigin(Uri apiBase, Uri? uri) =>
    uri != null &&
    const {'http', 'https'}.contains(apiBase.scheme) &&
    uri.scheme == apiBase.scheme &&
    uri.host == apiBase.host &&
    uri.port == apiBase.port &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;

Future<Uint8List?> privateRequestBytes(
  Stream<Uint8List>? stream,
  int maxBytes,
  PrivateDocumentLifetime life,
) async {
  if (stream == null) return null;
  final iterator = StreamIterator(stream);
  final bytes = BytesBuilder();
  try {
    while (await life.wait(iterator.moveNext())) {
      final chunk = iterator.current;
      if (chunk.length > maxBytes - bytes.length) {
        throw privateDocumentError(
          life.options,
          'Private document request exceeds limit',
        );
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  } finally {
    unawaited(iterator.cancel());
  }
}

DioException privateDocumentError(RequestOptions options, String message) =>
    DioException(requestOptions: options, message: message);

/// One budget for sending, receiving headers, and reading a private body.
/// The transport is aborted even while the consumer pauses reading.
class PrivateDocumentLifetime {
  PrivateDocumentLifetime(
    this.options,
    this.deadline, {
    required this.onAbort,
  }) {
    _timer = Timer(
      deadline,
      () => abort(
        DioException.receiveTimeout(timeout: deadline, requestOptions: options),
      ),
    );
  }

  final RequestOptions options;
  final Duration deadline;
  final void Function() onAbort;
  final cancelled = Completer<void>();
  DioException? _failure;
  void Function(DioException)? _abortPending;
  late final Timer _timer;

  void abort([DioException? error]) {
    if (_failure != null) return;
    final failure =
        error ??
        DioException.requestCancelled(
          requestOptions: options,
          reason: 'Private document request cancelled',
        );
    _failure = failure;
    _timer.cancel();
    _abortPending?.call(failure);
    _abortPending = null;
    cancelled.complete();
    onAbort();
  }

  void check() {
    if (_failure case final error?) throw error;
    final cancelled = options.cancelToken?.cancelError;
    if (cancelled != null) throw cancelled;
  }

  Future<T> wait<T>(Future<T> pending) {
    final result = Completer<T>();
    // At most one read or fetch is outstanding. Do not retain a cancellation
    // subscriber for every previous chunk of a long but bounded download.
    if (_failure case final error?) {
      result.completeError(error);
    } else {
      _abortPending = result.completeError;
    }
    unawaited(
      pending.then(
        (value) {
          if (result.isCompleted) return;
          _abortPending = null;
          result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (result.isCompleted) return;
          _abortPending = null;
          result.completeError(error, stack);
        },
      ),
    );
    return result.future;
  }
}

import 'dart:async';

import 'package:dio/dio.dart';

import 'assistant_api.dart';

/// One send, with cancellation independent of history and action requests.
final class AssistantGeneration {
  AssistantGeneration(this._send);

  final Stream<AssistantUpdate> Function(CancelToken) _send;
  final _token = CancelToken();
  final _completion = Completer<void>();
  StreamSubscription<AssistantUpdate>? _subscription;
  Future<void>? _closing;
  bool stopped = false;

  Future<void> run(void Function(AssistantUpdate) onUpdate) {
    _subscription = _send(_token).listen(
      (update) {
        if (_token.isCancelled) return;
        onUpdate(update);
        if (update is AssistantDone) {
          // The server has already committed this exchange. A delayed socket
          // teardown must not leave the composer waiting after a terminal frame.
          _finish();
          close().ignore();
        }
      },
      onDone: () {
        _subscription = null;
        _finish();
      },
      onError: (Object error, StackTrace stackTrace) {
        _subscription = null;
        if (!_completion.isCompleted) {
          _completion.completeError(error, stackTrace);
        }
      },
      cancelOnError: true,
    );
    return _completion.future;
  }

  Future<void> stop() {
    stopped = true;
    final closing = close();
    // Cancellation has been dispatched; a delayed socket teardown must not
    // keep the composer busy. The request key still protects a retry.
    _finish();
    return closing;
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _token.cancel();
    try {
      final cancellation = _subscription?.cancel();
      _subscription = null;
      await cancellation;
    } on DioException catch (error) {
      // The transport may report cancellation instead of closing normally.
      if (!CancelToken.isCancel(error)) rethrow;
    } finally {
      _finish();
    }
  }

  void _finish() {
    if (!_completion.isCompleted) _completion.complete();
  }
}

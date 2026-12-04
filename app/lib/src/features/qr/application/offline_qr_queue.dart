import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/database/app_database.dart';
import '../../listings/application/listings.dart';
import '../data/offline_qr_store.dart';
import '../domain/qr_document.dart';

bool get supportsOfflineQr =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final offlineQrOwnerProvider = FutureProvider<String?>((ref) {
  final auth = ref.watch(authStatusProvider).asData?.value;
  if (auth != AuthenticationStatus.authenticated) return null;
  return ref.watch(authStorageProvider).cacheNamespace();
});

final offlineQrScansProvider = StreamProvider.autoDispose
    .family<List<OfflineQrScanRow>, (String, String)>((ref, ids) {
      final owner = ref.watch(offlineQrOwnerProvider).asData?.value;
      return owner == null
          ? Stream.value(const [])
          : ref.watch(offlineQrStoreProvider).watch(owner, ids);
    });

/// Runs for the authenticated app session, independently of the QR screen.
final offlineQrQueueProvider = Provider<OfflineQrQueue>((ref) {
  final queue = OfflineQrQueue(ref);
  ref
    ..listen(offlineQrOwnerProvider, (_, _) => queue.sessionChanged())
    ..listen(networkAvailabilityProvider, (previous, next) {
      if (next.asData?.value == true) {
        queue.reconnected(previous?.value == false);
      }
    })
    ..listen(networkStatusProvider, (_, online) {
      if (online) queue.kick();
    })
    ..onDispose(queue.dispose);
  final lifecycle = AppLifecycleListener(onResume: queue.kick);
  ref.onDispose(lifecycle.dispose);
  return queue;
});

/// Keeps connectivity and authentication subscriptions active between screens.
void startOfflineQrQueueRuntime(ProviderContainer container) {
  container.listen(offlineQrQueueProvider, (_, _) {});
  container.read(offlineQrQueueProvider).kick();
}

class OfflineQrQueue {
  OfflineQrQueue(this._ref);

  final Ref _ref;
  Timer? _timer;
  CancelToken? _session;
  DateTime? _retryAfter;
  DateTime? _localRetryAfter;
  int _retryStep = 0;
  bool _running = false;
  bool _scheduled = false;
  bool _wakeRequested = false;

  static const _backoff = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  String? get _owner => _ref.read(offlineQrOwnerProvider).asData?.value;

  void sessionChanged() {
    dispose();
    kick();
  }

  void dispose() {
    _timer?.cancel();
    _session?.cancel();
    _session = null;
    _retryAfter = null;
    _localRetryAfter = null;
    _retryStep = 0;
  }

  Future<void> enqueue(
    QrScanDocument document,
    OfflineQrPayload payload,
  ) async {
    final owner = _owner;
    if (owner == null) throw StateError('Offline QR requires a local session');
    await _ref.read(offlineQrStoreProvider).enqueue(owner, document, payload);
    if (_ref.mounted && _owner == owner) kick();
  }

  void reconnected(bool changed) {
    if (changed) {
      _localRetryAfter = null;
      _retryStep = 0;
    }
    kick();
  }

  void checkConnection() {
    _localRetryAfter = null;
    _ref.invalidate(networkAvailabilityProvider);
    kick();
  }

  void kick() {
    if (_scheduled) return;
    if (_running) {
      _wakeRequested = true;
      return;
    }
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_ref.mounted) unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    _timer?.cancel();
    final owner = _owner;
    if (owner == null ||
        _ref.read(networkAvailabilityProvider).asData?.value == false) {
      return;
    }
    final retryAfter = _retryAfter ?? _localRetryAfter;
    if (retryAfter != null && retryAfter.isAfter(clock.now())) {
      _retry(retryAfter.difference(clock.now()));
      return;
    }
    final session = _session ??= CancelToken();
    _running = true;
    try {
      final store = _ref.read(offlineQrStoreProvider);
      final scans = await store.pending(owner);
      for (final scan in scans) {
        if (!_ref.mounted || session.isCancelled || _owner != owner) return;
        if (_ref.read(networkAvailabilityProvider).asData?.value == false) {
          return;
        }
        if (!await _send(store, session, scan)) return;
      }
    } on Object {
      // A database failure leaves the request intact. Errors can contain
      // request data, so keep diagnostics out of logs and provider errors.
      if (_ref.mounted && !session.isCancelled) _retryLater();
    } finally {
      _running = false;
      if (_wakeRequested) {
        _wakeRequested = false;
        if (_ref.mounted) kick();
      }
    }
  }

  Future<bool> _send(
    OfflineQrStore store,
    CancelToken session,
    OfflineQrScanRow scan,
  ) async {
    final document = scan.document;
    if (document == null) {
      await store.finish(scan, OfflineQrOutcome.rejected);
      return true;
    }
    var outcome = OfflineQrOutcome.confirmed;
    String? code;
    try {
      await _ref
          .read(campusApiProvider)
          .qr
          .scanOfflineQr(
            listingId: scan.listingId,
            interactionId: scan.interactionId,
            body: OfflineQrScanInput(
              payload: document.payload,
              signature: document.signature,
            ),
            options: Options(
              headers: {idempotencyKeyHeader: scan.idempotencyKey},
            ),
            cancelToken: session,
          );
    } on Object catch (error) {
      if (!_ref.mounted || session.isCancelled) return false;
      final failure = ApiFailure.from(error);
      final (status, problem) = switch (failure) {
        ProblemFailure(:final status, :final code) => (status, code),
        _ => (error is DioException ? error.response?.statusCode : null, null),
      };
      if (problem == ProblemCode.qrAlreadyConfirmed) {
        outcome = OfflineQrOutcome.alreadyConfirmed;
      } else if (status != null &&
          status >= 400 &&
          status < 500 &&
          status != 401 &&
          status != 408 &&
          status != 426 &&
          status != 429 &&
          problem != ProblemCode.consentRequired) {
        outcome = OfflineQrOutcome.rejected;
        // Keep only recognized machine-readable reasons, never response text.
        if (problem is ProblemCodeKnown) code = problem.toJson();
      } else {
        final retryAfter = failure is ProblemFailure
            ? failure.retryAfter
            : null;
        _retryLater(retryAfter);
        return false;
      }
    }
    if (!_ref.mounted || session.isCancelled || _owner != scan.owner) {
      return false;
    }
    await store.finish(scan, outcome, problemCode: code);
    _retryAfter = null;
    _localRetryAfter = null;
    _retryStep = 0;
    if (_ref.mounted && !session.isCancelled) {
      invalidateInteractionLists(_ref.invalidate);
    }
    return true;
  }

  void _retryLater([Duration? retryAfter]) {
    if (retryAfter != null) {
      _retryAfter = clock.now().add(retryAfter);
      _retry(retryAfter);
      return;
    }
    _retryAfter = null;
    final delay = _backoff[_retryStep];
    if (_retryStep < _backoff.length - 1) _retryStep++;
    _localRetryAfter = clock.now().add(delay);
    _retry(delay);
  }

  void _retry(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, kick);
  }
}

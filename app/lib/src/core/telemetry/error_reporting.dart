import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'error_event.dart';
import 'error_reporting_config.dart';
import 'error_transport.dart';

Future<bool> initializeErrorReporting(
  ErrorReportingConfig config, {
  Transport? transport,
}) async {
  if (kIsWeb ||
      defaultTargetPlatform != TargetPlatform.android ||
      config.parsedDsn == null) {
    return false;
  }
  try {
    // Dart-only initialization keeps native caches and automatic capture off.
    await Sentry.init((options) {
      options
        ..dsn = config.dsn
        ..release = config.release
        ..environment = config.environment
        ..debug = false
        ..sendDefaultPii = false
        ..sendClientReports = false
        ..enablePrintBreadcrumbs = false
        ..recordHttpBreadcrumbs = false
        ..captureFailedRequests = false
        ..attachThreads = false
        ..enableDartSymbolication = false
        ..maxBreadcrumbs = 0
        ..maxQueueSize = config.maxPending
        ..tracesSampleRate = null
        ..tracesSampler = null
        ..beforeSend = ErrorEventRedactor(config).call
        ..transport = transport ?? ErrorTransport(config);
      options.beforeBreadcrumb = (_, _) => null;
      options.beforeSendTransaction = (_, _) => null;
      options.beforeSendFeedback = (_, _) => null;
      options.beforeSendLog = (_, _) => null;
      options.beforeSendMetric = (_, _) => null;
      options.tracePropagationTargets.clear();
      for (final integration in options.integrations) {
        options.removeIntegration(integration);
      }
      options.addIntegration(IsolateErrorIntegration());
      options.addIntegration(FlutterErrorReporting());
    });
    return true;
  } catch (_) {
    await Sentry.close();
    return false;
  }
}

class FlutterErrorReporting implements Integration<SentryOptions> {
  FlutterExceptionHandler? _previousFlutter;
  FlutterExceptionHandler? _flutter;
  bool Function(Object, StackTrace)? _previousAsync;
  bool Function(Object, StackTrace)? _async;

  @override
  void call(Hub hub, SentryOptions options) {
    _previousFlutter = FlutterError.onError;
    _previousAsync = PlatformDispatcher.instance.onError;
    _flutter = (details) {
      unawaited(_capture(details.exception, details.stack, 'FlutterError'));
      _previousFlutter?.call(details);
    };
    _async = (error, stack) {
      unawaited(_capture(error, stack, 'PlatformDispatcher.onError'));
      _previousAsync?.call(error, stack);
      return true;
    };
    FlutterError.onError = _flutter;
    PlatformDispatcher.instance.onError = _async;
  }

  Future<void> _capture(
    Object error,
    StackTrace? stack,
    String mechanism,
  ) async {
    try {
      await Sentry.captureException(
        ThrowableMechanism(Mechanism(type: mechanism, handled: false), error),
        stackTrace: stack,
      );
    } catch (_) {
      // A reporting failure must not create another uncaught error.
    }
  }

  @override
  void close() {
    if (FlutterError.onError == _flutter) {
      FlutterError.onError = _previousFlutter;
    }
    if (PlatformDispatcher.instance.onError == _async) {
      PlatformDispatcher.instance.onError = _previousAsync;
    }
  }
}

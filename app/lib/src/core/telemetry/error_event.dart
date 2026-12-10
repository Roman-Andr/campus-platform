import 'package:sentry_flutter/sentry_flutter.dart';

import 'error_reporting_config.dart';

class ErrorEventRedactor {
  ErrorEventRedactor(this.config);

  final ErrorReportingConfig config;

  SentryEvent? call(SentryEvent event, Hint hint) {
    if (event.type != null || (event.exceptions?.isEmpty ?? true)) return null;
    final exception = event.exceptions!.last;
    final frames = [
      for (final frame in exception.stackTrace?.frames ?? <SentryStackFrame>[])
        if (_sourcePath.hasMatch(frame.absPath ?? ''))
          SentryStackFrame(
            absPath: frame.absPath,
            function: _function.hasMatch(frame.function ?? '')
                ? frame.function
                : null,
            lineNo: frame.lineNo,
            colNo: frame.colNo,
            inApp: true,
          ),
    ];
    final mechanism = exception.mechanism;
    return SentryEvent(
      eventId: event.eventId,
      timestamp: event.timestamp,
      platform: 'dart',
      release: config.release,
      environment: config.environment,
      level: event.level ?? SentryLevel.error,
      exceptions: [
        SentryException(
          type: _exceptionTypes.contains(exception.type)
              ? exception.type
              : 'Exception',
          value: '[Filtered]',
          stackTrace: frames.isEmpty
              ? null
              : SentryStackTrace(
                  frames: frames
                      .skip(
                        frames.length > config.maxFrames
                            ? frames.length - config.maxFrames
                            : 0,
                      )
                      .toList(),
                ),
          mechanism: Mechanism(
            type: switch (mechanism?.type) {
              'FlutterError' => 'FlutterError',
              'PlatformDispatcher.onError' => 'PlatformDispatcher.onError',
              _ => 'generic',
            },
            handled: mechanism?.handled,
          ),
        ),
      ],
    );
  }

  static final _sourcePath = RegExp(
    r'^package:campus/(?:[a-z_][a-z0-9_]*/)*[a-z_][a-z0-9_]*\.dart$',
  );
  static final _function = RegExp(
    r'^[a-zA-Z_$][a-zA-Z0-9_$]*(?:\.[a-zA-Z_$][a-zA-Z0-9_$]*)*$',
  );
  static const _exceptionTypes = {
    'Error',
    'Exception',
    'AssertionError',
    '_AssertionError',
    'StateError',
    'ArgumentError',
    'RangeError',
    'FormatException',
    'TimeoutException',
    'TypeError',
    '_TypeError',
    'NoSuchMethodError',
    'UnsupportedError',
    'UnimplementedError',
    'FlutterError',
    'PlatformException',
    'MissingPluginException',
    'DioException',
    'SocketException',
    'HandshakeException',
    'FileSystemException',
    'SqliteException',
  };
}

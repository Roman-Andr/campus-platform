import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

class ErrorReportingConfig {
  const ErrorReportingConfig({
    this.dsn = '',
    this.environment = 'development',
    required this.release,
    this.maxPending = 4,
    this.maxEventsPerMinute = 10,
    this.timeout = const Duration(seconds: 3),
    this.maxEventBytes = 32768,
    this.maxFrames = 40,
  });

  ErrorReportingConfig.fromEnvironment(PackageInfo package)
    : dsn = const String.fromEnvironment('CAMPUS_SENTRY_DSN'),
      environment = const String.fromEnvironment(
        'CAMPUS_ENVIRONMENT',
        defaultValue: 'development',
      ),
      release = const String.fromEnvironment('CAMPUS_RELEASE').isNotEmpty
          ? const String.fromEnvironment('CAMPUS_RELEASE')
          : 'campus-android@${package.version}+${package.buildNumber}',
      maxPending = const int.fromEnvironment(
        'CAMPUS_SENTRY_MAX_PENDING',
        defaultValue: 4,
      ),
      maxEventsPerMinute = const int.fromEnvironment(
        'CAMPUS_SENTRY_MAX_EVENTS_PER_MINUTE',
        defaultValue: 10,
      ),
      timeout = const Duration(
        milliseconds: int.fromEnvironment(
          'CAMPUS_SENTRY_TIMEOUT_MS',
          defaultValue: 3000,
        ),
      ),
      maxEventBytes = const int.fromEnvironment(
        'CAMPUS_SENTRY_MAX_EVENT_BYTES',
        defaultValue: 32768,
      ),
      maxFrames = const int.fromEnvironment(
        'CAMPUS_SENTRY_MAX_FRAMES',
        defaultValue: 40,
      );

  final String dsn;
  final String environment;
  final String release;
  final int maxPending;
  final int maxEventsPerMinute;
  final Duration timeout;
  final int maxEventBytes;
  final int maxFrames;

  Dsn? get parsedDsn {
    final uri = Uri.tryParse(dsn);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(uri.userInfo) ||
        uri.pathSegments.isEmpty ||
        !RegExp(r'^\d+$').hasMatch(uri.pathSegments.last)) {
      return null;
    }
    final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
    if (uri.scheme != 'https' &&
        !(kDebugMode && local && uri.scheme == 'http')) {
      return null;
    }
    if (environment.isEmpty ||
        release.isEmpty ||
        maxPending <= 0 ||
        maxEventsPerMinute <= 0 ||
        timeout <= Duration.zero ||
        maxEventBytes <= 0 ||
        maxFrames <= 0) {
      return null;
    }
    return Dsn.parse(dsn);
  }
}

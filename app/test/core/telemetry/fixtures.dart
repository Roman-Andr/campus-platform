import 'dart:convert';
import 'dart:io';

import 'package:campus/src/core/telemetry/error_reporting_config.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

const reportingConfig = ErrorReportingConfig(
  dsn: 'https://publickey@errors.example.invalid/1',
  environment: 'test',
  release: 'campus-android@1.2.3+45',
);

SentryEvent privateEvent() {
  final json = jsonDecode(
    File('test/core/telemetry/fixtures/private_event.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final exceptions =
      (json['exception'] as Map<String, dynamic>)['values'] as List<dynamic>;
  for (final exception in exceptions.cast<Map<String, dynamic>>()) {
    final stack = exception['stacktrace'] as Map<String, dynamic>;
    stack['registers'] = (stack['registers'] as Map<String, dynamic>)
        .cast<String, String>();
    final frames = stack['frames'] as List<dynamic>;
    for (final frame in frames.cast<Map<String, dynamic>>()) {
      for (final key in ['pre_context', 'post_context']) {
        if (frame[key] != null) {
          frame[key] = (frame[key] as List<dynamic>).cast<String>();
        }
      }
    }
  }
  return SentryEvent.fromJson(json);
}

SentryEnvelope privateEnvelope() => SentryEnvelope.fromEvent(
  privateEvent(),
  SdkVersion(name: 'fixture-private-sdk', version: 'fixture-private-version'),
  dsn: 'https://fixture-private-dsn@example.invalid/1',
  attachments: [
    SentryAttachment.fromIntList(
      utf8.encode('fixture-private-attachment-text'),
      'fixture-private-queue.json',
    ),
  ],
);

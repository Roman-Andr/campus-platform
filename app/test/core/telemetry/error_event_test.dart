import 'dart:convert';
import 'dart:io';

import 'package:campus/src/core/telemetry/error_event.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'fixtures.dart';

void main() {
  final redact = ErrorEventRedactor(reportingConfig);

  test('keeps only error classification and source coordinates', () {
    final source = privateEvent();
    final event = redact(source, Hint())!;
    final json = jsonEncode(event.toJson());
    expect(json, isNot(contains('fixture')));
    expect(event.eventId, source.eventId);
    expect(event.timestamp, source.timestamp);
    expect(event.release, 'campus-android@1.2.3+45');
    expect(event.environment, 'test');
    expect(event.platform, 'dart');
    expect(event.exceptions!.single.toJson(), {
      'type': 'StateError',
      'value': '[Filtered]',
      'mechanism': {'type': 'FlutterError', 'handled': false},
      'stacktrace': {
        'frames': [
          {
            'abs_path': 'package:campus/src/features/chat/chat.dart',
            'function': 'ChatQueue.flush',
            'lineno': 42,
            'colno': 7,
            'in_app': true,
          },
        ],
      },
    });
    expect(event.toJson().keys.toSet(), {
      'event_id',
      'timestamp',
      'platform',
      'release',
      'environment',
      'level',
      'exception',
    });
    expect(jsonEncode(source.toJson()), contains('fixture-private-exception'));
    expect(
      jsonEncode(redact(event, Hint())!.toJson()),
      json,
      reason: 'The transport repeats the same redaction after beforeSend.',
    );
  });

  test('fixture covers every sensitive part of the error envelope', () {
    final fixture = File('test/core/telemetry/fixtures/private_event.json')
        .readAsStringSync();
    for (final field in [
      'email',
      'username',
      'Authorization',
      'cookies',
      'chat_outbox',
      'offline_queue',
      'qr',
      'vars',
      'context_line',
      'breadcrumbs',
      'unknown_event_field',
    ]) {
      expect(fixture, contains('"$field"'));
    }
  });

  test('drops messages, transactions and feedback', () {
    expect(
      redact(SentryEvent(message: SentryMessage('secret')), Hint()),
      isNull,
    );
    expect(redact(SentryEvent(type: 'transaction'), Hint()), isNull);
    expect(redact(SentryEvent(type: 'feedback'), Hint()), isNull);
  });

  test('does not trust exception types, mechanisms or function strings', () {
    final source = privateEvent();
    source.exceptions!.single
      ..type = 'fixture-private-type'
      ..mechanism = Mechanism(type: 'fixture-private-mechanism');
    source.exceptions!.single.stackTrace!.frames.last.function =
        'fixture.student@example.invalid';
    final event = redact(source, Hint())!;
    expect(event.exceptions!.single.type, 'Exception');
    expect(event.exceptions!.single.mechanism!.type, 'generic');
    expect(jsonEncode(event.toJson()), isNot(contains('fixture')));
  });

  test('caps frames and retains the most recent app call', () {
    final source = SentryEvent(
      exceptions: [
        SentryException(
          type: 'StateError',
          value: 'secret',
          stackTrace: SentryStackTrace(
            frames: [
              for (var line = 1; line <= 100; line++)
                SentryStackFrame(
                  absPath: 'package:campus/main.dart',
                  lineNo: line,
                ),
            ],
          ),
        ),
      ],
    );
    final frames = redact(
      source,
      Hint(),
    )!.exceptions!.single.stackTrace!.frames;
    expect(frames, hasLength(reportingConfig.maxFrames));
    expect(frames.last.lineNo, 100);
  });
}

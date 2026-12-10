import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/telemetry/error_reporting_config.dart';
import 'package:campus/src/core/telemetry/error_transport.dart';
import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'fixtures.dart';

void main() {
  test(
    'sends only the reconstructed event, never attachments or headers',
    () async {
      final wire = _Wire();
      final transport = ErrorTransport(reportingConfig, adapter: wire.adapter);
      expect(await transport.send(privateEnvelope()), privateEvent().eventId);
      expect(wire.bodies, hasLength(1));
      expect(wire.bodies.single, isNot(contains('fixture')));
      final lines = wire.bodies.single.split('\n');
      expect(lines, hasLength(3));
      final header = jsonDecode(lines.first) as Map<String, Object?>;
      expect(header.keys.toSet(), {'event_id', 'sdk'});
      expect(jsonDecode(lines[1]), containsPair('type', 'event'));
      final event = jsonDecode(lines[2]) as Map<String, Object?>;
      expect(event['release'], reportingConfig.release);
      expect(event['environment'], reportingConfig.environment);
      expect(
        wire.options.single.uri,
        Uri.parse('https://errors.example.invalid/api/1/envelope/'),
      );
      expect(wire.options.single.followRedirects, isFalse);
      expect(wire.closed, 1);
    },
  );

  test('skips messages and non-error envelope items', () async {
    final wire = _Wire();
    final transport = ErrorTransport(reportingConfig, adapter: wire.adapter);
    final envelope = SentryEnvelope.fromEvent(
      SentryEvent(message: SentryMessage('secret')),
      SdkVersion(name: 'test', version: '1'),
    );
    expect(await transport.send(envelope), const SentryId.empty());
    expect(wire.options, isEmpty);
  });

  test('limits burst attempts and resets the time window', () async {
    var now = DateTime.utc(2026);
    final wire = _Wire(status: 503);
    final transport = ErrorTransport(
      ErrorReportingConfig(
        dsn: reportingConfig.dsn,
        release: reportingConfig.release,
        maxEventsPerMinute: 2,
      ),
      adapter: wire.adapter,
    );
    await withClock(Clock(() => now), () async {
      for (var i = 0; i < 20; i++) {
        expect(await transport.send(privateEnvelope()), const SentryId.empty());
      }
      expect(wire.options, hasLength(2));
      now = now.add(const Duration(minutes: 1));
      await transport.send(privateEnvelope());
      expect(wire.options, hasLength(3));
    });
  });

  test('drops overflow without retaining a queue', () async {
    final wire = _Wire(hang: true);
    final transport = ErrorTransport(
      ErrorReportingConfig(
        dsn: reportingConfig.dsn,
        release: reportingConfig.release,
        maxPending: 1,
      ),
      adapter: wire.adapter,
    );
    final first = transport.send(privateEnvelope());
    await wire.started.future;
    expect(await transport.send(privateEnvelope()), const SentryId.empty());
    expect(wire.options, hasLength(1));
    wire.hang = false;
    wire.finish.complete();
    await first;
    await transport.send(privateEnvelope());
    expect(wire.options, hasLength(2));
  });

  test('cancels stalled delivery, frees the slot and never retries', () async {
    final wire = _Wire(hang: true);
    final transport = ErrorTransport(
      ErrorReportingConfig(
        dsn: reportingConfig.dsn,
        release: reportingConfig.release,
        maxPending: 1,
        timeout: const Duration(milliseconds: 20),
      ),
      adapter: wire.adapter,
    );
    expect(await transport.send(privateEnvelope()), const SentryId.empty());
    expect(wire.cancelled, 1);
    expect(wire.closed, 1);
    wire.hang = false;
    expect(await transport.send(privateEnvelope()), privateEvent().eventId);
    expect(wire.options, hasLength(2));
  });

  test('does not send oversized events', () async {
    final wire = _Wire();
    final transport = ErrorTransport(
      ErrorReportingConfig(
        dsn: reportingConfig.dsn,
        release: reportingConfig.release,
        maxEventBytes: 1,
      ),
      adapter: wire.adapter,
    );
    expect(await transport.send(privateEnvelope()), const SentryId.empty());
    expect(wire.options, isEmpty);
    expect(wire.closed, 1);
  });
}

class _Wire {
  _Wire({this.status = 200, this.hang = false});

  final int status;
  bool hang;
  final options = <RequestOptions>[];
  final bodies = <String>[];
  final started = Completer<void>();
  final finish = Completer<void>();
  int cancelled = 0;
  int closed = 0;

  HttpClientAdapter adapter() => _Adapter(this);
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.wire);

  final _Wire wire;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    wire.options.add(options);
    final bytes = await requestStream!.fold<List<int>>(
      [],
      (bytes, chunk) => bytes..addAll(chunk),
    );
    wire.bodies.add(utf8.decode(bytes));
    if (!wire.started.isCompleted) wire.started.complete();
    if (wire.hang) {
      await Future.any([
        wire.finish.future,
        cancelFuture!.then((_) {
          wire.cancelled++;
          throw StateError('Cancelled');
        }),
      ]);
    }
    return ResponseBody.fromString('{}', wire.status);
  }

  @override
  void close({bool force = false}) => wire.closed++;
}

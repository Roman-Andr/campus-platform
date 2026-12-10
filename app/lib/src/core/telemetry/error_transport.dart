import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'error_event.dart';
import 'error_reporting_config.dart';

class ErrorTransport implements Transport {
  ErrorTransport(this.config, {this.adapter})
    : _redact = ErrorEventRedactor(config);

  final ErrorReportingConfig config;
  final HttpClientAdapter Function()? adapter;
  final ErrorEventRedactor _redact;
  final _serialization = SentryOptions();
  DateTime? _window;
  int _attempts = 0;
  int _pending = 0;

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    if (_pending >= config.maxPending) return const SentryId.empty();
    final now = clock.now();
    if (_window == null ||
        now.difference(_window!) >= const Duration(minutes: 1)) {
      _window = now;
      _attempts = 0;
    }
    if (_attempts >= config.maxEventsPerMinute) return const SentryId.empty();
    final dsn = config.parsedDsn;
    if (dsn == null) return const SentryId.empty();

    for (final item in envelope.items) {
      final source = item.originalObject;
      if (item.header.type != 'event' || source is! SentryEvent) continue;
      final event = _redact(source, Hint());
      if (event == null) continue;
      _attempts++;
      _pending++;
      final dio = Dio(
        BaseOptions(
          connectTimeout: config.timeout,
          sendTimeout: config.timeout,
          receiveTimeout: config.timeout,
          followRedirects: false,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
      if (adapter != null) dio.httpClientAdapter = adapter!();
      final cancel = CancelToken();
      final timer = Timer(config.timeout, cancel.cancel);
      try {
        // Rebuild the envelope: attachments and trace headers bypass beforeSend.
        final safe = SentryEnvelope.fromEvent(event, _serialization.sdk);
        final body = await safe
            .envelopeStream(_serialization)
            .fold<List<int>>([], (bytes, chunk) => bytes..addAll(chunk));
        if (body.length > config.maxEventBytes) return const SentryId.empty();
        final response = await dio.post<ResponseBody>(
          dsn.postUri.toString(),
          data: Stream.value(body),
          cancelToken: cancel,
          options: Options(
            headers: {
              'Content-Type': 'application/x-sentry-envelope',
              'Content-Length': body.length,
              'X-Sentry-Auth':
                  'Sentry sentry_version=7, sentry_key=${dsn.publicKey}',
            },
          ),
        );
        await response.data?.stream.listen((_) {}).cancel();
        return response.statusCode == 200
            ? event.eventId
            : const SentryId.empty();
      } catch (_) {
        return const SentryId.empty();
      } finally {
        timer.cancel();
        dio.close(force: true);
        _pending--;
      }
    }
    return const SentryId.empty();
  }
}

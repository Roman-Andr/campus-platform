import 'dart:convert';

import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/calendar/application/calendar_subscription.dart';
import 'package:campus/src/features/calendar/presentation/add_to_calendar.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/event_widget_test.dart'
    show FakeEventBackend, account, organizerId, wide;

const _settings = '/api/v1/me/calendar-feed';
const _calendarLink = 'https://campus.test/api/v1/calendar/secret.ics';
const _rotatedLink = 'https://campus.test/api/v1/calendar/new-secret.ics';
const _ics =
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nSUMMARY:Лекция\r\nEND:VCALENDAR\r\n';

InMemorySettingsRepository _english() => InMemorySettingsRepository(
  const AppSettings(language: AppLanguage.english),
);

void main() {
  test('a stale local link cannot be copied after rotation', () {
    expect(currentCalendarLink('a', 'a\n$_calendarLink'), _calendarLink);
    expect(currentCalendarLink('b', 'a\n$_calendarLink'), isNull);
    expect(currentCalendarLink('b', null), isNull);
  });

  testWidgets('creates, copies, replaces and disables a subscription', (
    tester,
  ) async {
    wide(tester);
    String? generation;
    final copied = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map<Object?, Object?>)['text']);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path != _settings) return jsonBody(200, tokensJson(1));
        switch (options.method) {
          case 'GET':
            return jsonBody(200, {'generation': generation});
          case 'POST':
            final replaced = generation != null;
            generation = replaced ? 'second' : 'first';
            return jsonBody(200, {
              'generation': generation,
              'url': replaced ? _rotatedLink : _calendarLink,
            });
          case 'DELETE':
            generation = null;
            return jsonBody(204);
          default:
            throw StateError(options.method);
        }
      });
    final app = await tester.pumpCampusApp(_english(), adapter: adapter);
    final router = app.read(appRouterProvider)..go(AppRoutes.settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar subscription'));
    await tester.pumpAndSettle();
    expect(find.text('Subscription off'), findsOneWidget);

    await tester.tap(find.text('Create link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copied, [_calendarLink]);

    await tester.tap(find.text('Replace link'));
    await tester.pumpAndSettle();
    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar subscription'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(copied, [_calendarLink, _rotatedLink]);

    await tester.tap(find.text('Disable subscription'));
    await tester.pumpAndSettle();
    expect(find.text('Subscription off'), findsOneWidget);
    expect(find.text('Copy link'), findsNothing);
    final writes = adapter.sent.where(
      (call) => call.path == _settings && call.method != 'GET',
    );
    expect(writes.map((call) => call.method), ['POST', 'POST', 'DELETE']);
    expect(
      writes.map((call) => call.headers['Idempotency-Key']).toSet(),
      hasLength(3),
    );
    expect(
      writes.every((call) => call.headers['Idempotency-Key'] is String),
      isTrue,
    );
  });

  testWidgets('event card downloads an authenticated calendar file', (
    tester,
  ) async {
    wide(tester);
    final backend = FakeEventBackend();
    final path = '/api/v1/events/${backend.id}.ics';
    final adapter = FakeHttpAdapter(me: account(organizerId))
      ..route(
        (options) => options.path == path
            ? ResponseBody.fromString(
                _ics,
                200,
                headers: {
                  'content-type': ['text/calendar; charset=utf-8'],
                },
              )
            : backend.reply(options),
      );
    final saved = <(String, String)>[];
    final app = await tester.pumpCampusApp(
      _english(),
      adapter: adapter,
      overrides: [
        calendarFileSaverProvider.overrideWithValue((name, bytes) async {
          saved.add((name, utf8.decode(bytes)));
        }),
      ],
    );
    app.read(appRouterProvider).go('/listings/${backend.id}');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to calendar'));
    await tester.pumpAndSettle();
    final request = adapter.sent.singleWhere((call) => call.path == path);
    expect(request.headers['Authorization'], startsWith('Bearer '));
    expect(saved, [('campus-event', _ics)]);
  });
}

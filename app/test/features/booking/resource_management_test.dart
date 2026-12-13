import 'dart:convert';

import 'package:campus/src/features/booking/domain/resource_hours.dart';
import 'package:campus/src/features/booking/presentation/resource_management_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'booking_widget_test.dart' show pumpBooking, resourceId;

const area = {
  'city_id': 'city',
  'dormitory_id': 'dorm',
  'name': 'North Dormitory',
  'timezone': 'Europe/Minsk',
};

const settings = {
  'city_id': 'city',
  'dormitory_id': 'dorm',
  'slot_minutes': 30,
  'consecutive_limit': 2,
  'daily_limit': 3,
  'hours': [
    {'weekday': 0, 'opens': 480, 'closes': 600},
  ],
};

const resource = {
  ...settings,
  'id': resourceId,
  'name_en': 'Meeting room',
  'name_ru': 'Переговорная',
  'meeting_capacity': 5,
  'active': true,
  'version': 1,
};

void main() {
  test('opening hours use local minutes and support the end of the day', () {
    expect(parseResourceTime('8:15'), 495);
    expect(parseResourceTime('00:00'), 0);
    expect(parseResourceTime('24:00'), 1440);
    expect(parseResourceTime('24:01'), isNull);
    expect(parseResourceTime('20:60'), isNull);
    expect(parseResourceTime('20.30'), isNull);
    expect(formatResourceTime(1440), '24:00');
  });

  testWidgets('hides management actions when the server refuses access', (
    tester,
  ) async {
    await pumpBooking(tester, const ResourceManagementScreen(), (
      request,
      handler,
    ) {
      handler.reject(
        DioException.badResponse(
          statusCode: 403,
          requestOptions: request,
          response: Response(
            requestOptions: request,
            statusCode: 403,
            data: {
              'type': 'urn:problem:campus:forbidden',
              'title': 'Forbidden',
              'code': 'forbidden',
              'status': 403,
            },
          ),
        ),
      );
    });
    expect(find.text('You do not manage any resource areas.'), findsOneWidget);
    expect(find.text('Create resource'), findsNothing);
  });

  testWidgets('shows field errors, then displays and archives a pending edit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Map<String, Object?> saved = resource;
    var writes = 0;
    await pumpBooking(tester, const ResourceManagementScreen(), (
      request,
      handler,
    ) {
      if (request.method == 'GET') {
        handler.resolve(
          Response(
            requestOptions: request,
            data: {
              'items': [saved],
              'areas': [area],
            },
          ),
        );
        return;
      }
      writes++;
      expect(request.headers['Idempotency-Key'], isNotEmpty);
      final body = jsonDecode(request.data as String) as Map<String, Object?>;
      if (writes == 1) {
        expect(request.queryParameters, {'version': 1, 'defer': true});
        handler.reject(
          DioException.badResponse(
            statusCode: 422,
            requestOptions: request,
            response: Response(
              requestOptions: request,
              statusCode: 422,
              data: {
                'type': 'urn:problem:campus:validation_failed',
                'title': 'Invalid request',
                'code': 'validation_failed',
                'status': 422,
                'errors': [
                  {
                    'pointer': '#/consecutive_limit',
                    'detail': 'Server limit error',
                    'code': 'value_error',
                  },
                ],
              },
            ),
          ),
        );
        return;
      }
      if (writes == 2) {
        expect(body['consecutive_limit'], 1);
        expect(body['meeting_capacity'], 0);
        saved = {
          ...resource,
          'version': 2,
          'meeting_capacity': null,
          'pending_change': {
            'effective_at': '2026-12-18T07:00:00Z',
            'settings': {...settings, 'consecutive_limit': 1},
          },
        };
      } else {
        expect(request.queryParameters, {'version': 2, 'defer': false});
        expect(body['active'], isFalse);
        expect(body['consecutive_limit'], 2);
        expect(body.containsKey('meeting_capacity'), isFalse);
        saved = {...resource, 'active': false, 'version': 3};
      }
      handler.resolve(Response(requestOptions: request, data: saved));
    });
    await tester.tap(find.text('Meeting room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Server limit error'), findsOneWidget);
    final seats = find.widgetWithText(
      TextFormField,
      'Verified meeting-room seats',
    );
    expect(tester.widget<TextFormField>(seats).initialValue, '5');
    await tester.enterText(seats, '');

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Consecutive slots per person'),
      '1',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(writes, 2);
    expect(
      find.textContaining('Schedule or area change pending until'),
      findsOneWidget,
    );
    expect(find.textContaining('10:00'), findsOneWidget);

    await tester.tap(find.text('Meeting room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive resource'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Archive resource'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Archived'), findsOneWidget);
    expect(writes, 3);
  });
}

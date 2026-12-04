import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/booking/presentation/booking_screens.dart';
import 'package:campus/src/features/calendar/presentation/add_to_calendar.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'booking_grid_test.dart' show slot;

const resourceId = '40000000-0000-4000-8000-000000000001';

Map<String, Object?> booking({bool cancelled = false}) => {
  'id': '50000000-0000-4000-8000-000000000001',
  'resource_id': resourceId,
  'resource_name': 'Meeting room',
  'timezone': 'Europe/Minsk',
  'starts_at': '2026-12-18T07:00:00Z',
  'ends_at': '2026-12-18T08:00:00Z',
  'slot_count': 2,
  'cancelled_at': cancelled ? '2026-12-17T07:00:00Z' : null,
  'can_cancel': !cancelled,
};

Future<void> pumpBooking(
  WidgetTester tester,
  Widget screen,
  void Function(RequestOptions, RequestInterceptorHandler) onRequest, {
  Locale locale = const Locale('en'),
  Future<void> Function(String, Uint8List)? saveCalendar,
}) async {
  final dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: onRequest));
  addTearDown(dio.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        campusApiProvider.overrideWithValue(CampusApi(dio)),
        if (saveCalendar != null)
          calendarFileSaverProvider.overrideWithValue(saveCalendar),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (locale, label) in [
    (const Locale('en'), 'Add to calendar'),
    (const Locale('ru'), 'Добавить в календарь'),
  ]) {
    testWidgets('downloads a booking calendar file in ${locale.languageCode}', (
      tester,
    ) async {
      const ics = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n';
      (String, String)? saved;
      await pumpBooking(
        tester,
        const MyResourceBookingsScreen(),
        (request, handler) {
          expect(request.method, 'GET');
          if (request.path == '/api/v1/me/resource-bookings') {
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'items': [booking()],
                },
              ),
            );
          } else {
            expect(
              request.path,
              '/api/v1/me/resource-bookings/${booking()['id']}.ics',
            );
            handler.resolve(
              Response(
                requestOptions: request,
                data: ResponseBody.fromString(ics, 200),
              ),
            );
          }
        },
        locale: locale,
        saveCalendar: (name, bytes) async {
          saved = (name, utf8.decode(bytes));
        },
      );
      await tester.tap(find.widgetWithText(OutlinedButton, label));
      await tester.pumpAndSettle();
      expect(saved, ('campus-booking', ics));
    });
  }

  testWidgets('selects and books a consecutive run from a resource day', (
    tester,
  ) async {
    var booked = false;
    await pumpBooking(
      tester,
      const ResourceSlotsScreen(resourceId: resourceId),
      (request, handler) {
        expect(request.path, startsWith('/api/v1/resources/$resourceId/'));
        if (request.method == 'POST') {
          expect(request.path, endsWith('/bookings'));
          expect(jsonDecode(request.data as String), {
            'starts_at': '2026-12-18T07:00:00.000Z',
            'slot_count': 2,
          });
          booked = true;
          handler.resolve(
            Response(requestOptions: request, data: booking(), statusCode: 201),
          );
          return;
        }
        handler.resolve(
          Response(
            requestOptions: request,
            data: {
              'resource': {
                'id': resourceId,
                'name': 'Meeting room',
                'timezone': 'Europe/Minsk',
                'consecutive_limit': 2,
                'version': 1,
              },
              'day': '2026-12-18',
              'slots': [
                for (final minute in [0, 30])
                  {
                    ...slot(minute).toJson(),
                    'available': !booked,
                    'booked_by_me': booked,
                  },
              ],
            },
          ),
        );
      },
    );
    expect(find.text('10:00 – 10:30'), findsOneWidget);
    await tester.tap(find.text('Book slots').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('One more slot'));
    await tester.pumpAndSettle();
    expect(find.text('2 slots'), findsOneWidget);
    await tester.tap(find.text('Confirm booking'));
    await tester.pumpAndSettle();
    expect(booked, isTrue);
    expect(find.text('Booked by you'), findsNWidgets(2));
  });

  testWidgets('cancels an upcoming booking and reloads its status', (
    tester,
  ) async {
    var cancelled = false;
    await pumpBooking(tester, const MyResourceBookingsScreen(), (
      request,
      handler,
    ) {
      if (request.method == 'POST') {
        expect(
          request.path,
          '/api/v1/me/resource-bookings/${booking()['id']}/cancel',
        );
        cancelled = true;
      }
      handler.resolve(
        Response(
          requestOptions: request,
          data: request.method == 'POST'
              ? booking(cancelled: true)
              : {
                  'items': [booking(cancelled: cancelled)],
                },
        ),
      );
    });
    await tester.tap(find.text('Cancel booking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel booking'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Cancel booking'), findsNothing);
    expect(find.text('Add to calendar'), findsNothing);
  });
}

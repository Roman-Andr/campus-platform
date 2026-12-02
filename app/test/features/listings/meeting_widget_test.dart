import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/presentation/meeting_screen.dart';
import 'package:clock/clock.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';

void english(WidgetTester tester) {
  tester.platformDispatcher.localesTestValue = const [Locale('en')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

Map<String, Object?> meetingJson({
  String? scheduledAt,
  String? location,
  String? scheduledBy,
  String? proposedAt,
  String? proposedLocation,
  String? proposedBy,
  bool online = false,
  int version = 1,
}) => {
  'id': 'meeting-1',
  'version': version,
  'status': proposedAt == null ? 'scheduled' : 'proposed',
  'scheduled_at': scheduledAt,
  'location': location,
  'online': online,
  'scheduled_by_id': scheduledBy,
  'proposed_at': proposedAt,
  'proposed_location': proposedLocation,
  'proposed_by_id': proposedBy,
};

Map<String, Object?> interactionJson({
  Map<String, Object?>? meeting,
  String status = 'accepted',
}) => {
  'id': 'request-1',
  'listing_id': 'listing-1',
  'participant_id': 'other',
  'participant_name': 'Boris',
  'stage': null,
  'response_due_at': null,
  'executor': false,
  'status': status,
  'meeting': meeting,
};

Map<String, Object?> participationJson({Map<String, Object?>? meeting}) => {
  ...interactionJson(meeting: meeting),
  'participant_id': userJson['id']! as String,
  'participant_name': 'Ivan Ivanov',
  'created_at': '2026-11-14T00:00:00Z',
  'listing': {
    'id': 'listing-1',
    'kind': 'giveaway',
    'title': 'A desk',
    'status': 'busy',
    'city_timezone': 'Europe/Moscow',
  },
};

const citiesJson = {
  'items': [
    {
      'id': 'city-moscow',
      'code': 'moscow',
      'name': 'Moscow',
      'timezone': 'Europe/Moscow',
    },
  ],
};

/// A time at [hour] UTC a couple of days ahead, in the future for the test.
DateTime futureAt(int hour) {
  final now = clock.now().toUtc();
  return DateTime.utc(
    now.year,
    now.month,
    now.day,
    hour,
  ).add(const Duration(days: 2));
}

FakeHttpAdapter meetingServer({
  required Map<String, Object?> Function() participation,
  Map<String, Object?>? listing,
  Map<String, Object?> cities = citiesJson,
  ResponseBody Function(RequestOptions options)? onAccept,
  ResponseBody Function(RequestOptions options)? onPropose,
  ResponseBody Function(RequestOptions options)? onTransition,
}) => FakeHttpAdapter(feed: pageJson([]))
  ..route((options) {
    if (options.path.endsWith('/token/refresh')) {
      return jsonBody(200, tokensJson(1));
    }
    if (options.path.endsWith('/reservations/mine')) {
      return jsonBody(200, pageJson([participation()]));
    }
    if (options.method == 'GET' && options.path.endsWith('/cancellation')) {
      return jsonBody(200, interactionCancellationJson());
    }
    if (options.path.endsWith('/meeting/accept')) {
      return (onAccept ?? (_) => problemBody(404, 'not_found'))(options);
    }
    if (options.path.endsWith('/meeting/proposals')) {
      return (onPropose ?? (_) => problemBody(404, 'not_found'))(options);
    }
    if (options.path.endsWith('/transition')) {
      return (onTransition ?? (_) => problemBody(404, 'not_found'))(options);
    }
    if (options.path.endsWith('/cities')) return jsonBody(200, cities);
    return jsonBody(200, listing ?? listingJson(author: 'other'));
  });

Future<void> openMeeting(WidgetTester tester, FakeHttpAdapter adapter) async {
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(),
    adapter: adapter,
  );
  unawaited(
    container
        .read(appRouterProvider)
        .push(meetingPath('listing-1', 'request-1')),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('My and the listing card show the meeting and the proposal', (
    tester,
  ) async {
    english(tester);
    final scheduled = futureAt(15);
    final proposed = futureAt(17);
    final server = meetingServer(
      participation: () => participationJson(
        meeting: meetingJson(
          scheduledAt: scheduled.toIso8601String(),
          location: 'Library',
          scheduledBy: 'other',
          proposedAt: proposed.toIso8601String(),
          proposedLocation: 'Cafe',
          proposedBy: 'other',
          version: 2,
        ),
      ),
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await tester.tap(find.byKey(const Key('shell-tasks')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My participation'));
    await tester.pumpAndSettle();
    expect(find.text('Current meeting'), findsOneWidget);
    // 15:00 UTC is 18:00 in Moscow, in the meeting card itself.
    expect(
      find.descendant(
        of: find.byKey(const Key('meeting-request-1')),
        matching: find.textContaining('18:00'),
      ),
      findsOneWidget,
    );
    expect(find.text('Place: Library'), findsOneWidget);
    expect(find.text('New proposal'), findsOneWidget);
    expect(find.text('Place: Cafe'), findsOneWidget);
    expect(find.text('Waiting for your response'), findsOneWidget);
    expect(find.byKey(const Key('meeting-open-request-1')), findsOneWidget);

    unawaited(container.read(appRouterProvider).push('/listings/listing-1'));
    await tester.pumpAndSettle();
    expect(find.text('Current meeting'), findsOneWidget);
    expect(find.text('New proposal'), findsOneWidget);
  });

  testWidgets('confirming a proposal refreshes the meeting card', (
    tester,
  ) async {
    english(tester);
    final scheduled = futureAt(15);
    final proposed = futureAt(17);
    var confirmed = false;
    final server = meetingServer(
      participation: () => participationJson(
        meeting: confirmed
            ? meetingJson(
                scheduledAt: proposed.toIso8601String(),
                location: 'Cafe',
                scheduledBy: 'other',
                version: 3,
              )
            : meetingJson(
                scheduledAt: scheduled.toIso8601String(),
                location: 'Library',
                scheduledBy: 'other',
                proposedAt: proposed.toIso8601String(),
                proposedLocation: 'Cafe',
                proposedBy: 'other',
                version: 2,
              ),
      ),
      onAccept: (_) {
        confirmed = true;
        return jsonBody(
          200,
          meetingJson(
            scheduledAt: proposed.toIso8601String(),
            location: 'Cafe',
            scheduledBy: 'other',
            version: 3,
          ),
        );
      },
    );
    await openMeeting(tester, server);
    expect(find.text('Confirm'), findsOneWidget);
    await tester.tap(find.byKey(const Key('meeting-accept')));
    await tester.pumpAndSettle();
    final accept = server.sent.singleWhere(
      (request) => request.path.endsWith('/meeting/accept'),
    );
    expect(accept.json, {'version': 2});
    expect(accept.headers['Idempotency-Key'], isNotEmpty);
    expect(find.text('Meeting confirmed.'), findsOneWidget);
    expect(find.text('Place: Cafe'), findsOneWidget);
    expect(find.text('New proposal'), findsNothing);
    expect(find.text('Confirm'), findsNothing);
  });

  testWidgets('a stale proposal is explained and the card refreshes', (
    tester,
  ) async {
    english(tester);
    final scheduled = futureAt(15);
    final proposed = futureAt(17);
    var stale = false;
    final server = meetingServer(
      participation: () => participationJson(
        meeting: stale
            ? meetingJson(
                scheduledAt: scheduled.toIso8601String(),
                location: 'Library',
                scheduledBy: 'other',
                proposedAt: proposed
                    .add(const Duration(hours: 1))
                    .toIso8601String(),
                proposedLocation: 'New place',
                proposedBy: 'author',
                version: 3,
              )
            : meetingJson(
                scheduledAt: scheduled.toIso8601String(),
                location: 'Library',
                scheduledBy: 'other',
                proposedAt: proposed.toIso8601String(),
                proposedLocation: 'Old place',
                proposedBy: 'other',
                version: 2,
              ),
      ),
      onAccept: (_) {
        stale = true;
        return problemBody(409, 'meeting_stale');
      },
    );
    await openMeeting(tester, server);
    expect(find.text('Place: Old place'), findsOneWidget);
    await tester.tap(find.byKey(const Key('meeting-accept')));
    await tester.pumpAndSettle();
    expect(
      find.text('The proposal has changed. Check the new time and place.'),
      findsOneWidget,
    );
    expect(find.text('Place: New place'), findsOneWidget);
    expect(find.text('Place: Old place'), findsNothing);
  });

  testWidgets('rescheduling edits campus fields and sends the exact instant', (
    tester,
  ) async {
    english(tester);
    final now = DateTime.utc(2026, 11, 16, 22);
    final scheduled = DateTime.utc(2026, 11, 18, 22, 10, 35);
    final changed = DateTime.utc(2026, 11, 19, 22, 45);
    var proposed = false;
    Map<String, Object?> state() => meetingJson(
      scheduledAt: scheduled.toIso8601String(),
      location: 'Library',
      scheduledBy: 'other',
      proposedAt: proposed ? changed.toIso8601String() : null,
      proposedLocation: proposed ? 'Cafe' : null,
      proposedBy: proposed ? userJson['id']! as String : null,
      version: proposed ? 2 : 1,
    );
    final server = meetingServer(
      participation: () => participationJson(meeting: state()),
      onPropose: (_) {
        proposed = true;
        return jsonBody(200, state());
      },
    );

    await withClock(Clock.fixed(now), () async {
      await openMeeting(tester, server);
      await _tapMeetingField(tester, 'meeting-propose');
      expect(find.text('Current meeting'), findsOneWidget);
      expect(find.text('Moscow · UTC+3'), findsOneWidget);
      final place = find.byKey(const Key('meeting-place'));
      await tester.enterText(place, '  Cafe  ');

      await _tapMeetingField(tester, 'meeting-date');
      final dateDialog = find.byType(DatePickerDialog);
      final datePicker = tester.widget<DatePickerDialog>(dateDialog);
      expect(datePicker.currentDate, DateTime(2026, 11, 17));
      expect(datePicker.firstDate, DateTime(2026, 11, 17));
      expect(datePicker.initialDate, DateTime(2026, 11, 19));
      await tester.tap(find.text('20'));
      await _finishPicker(tester, dateDialog, 'Cancel');
      expect(find.byType(TimePickerDialog), findsNothing);
      expect(find.text('Nov 19, 2026'), findsOneWidget);
      expect(find.text('01:10'), findsOneWidget);

      await _tapMeetingField(tester, 'meeting-date');
      await tester.tap(find.text('20'));
      await _finishPicker(tester, dateDialog, 'OK');
      expect(find.byType(TimePickerDialog), findsNothing);
      expect(find.text('Nov 20, 2026'), findsOneWidget);
      expect(find.text('01:10'), findsOneWidget);

      final timeDialog = find.byType(TimePickerDialog);
      await _tapMeetingField(tester, 'meeting-time');
      expect(
        tester.widget<TimePickerDialog>(timeDialog).initialTime,
        const TimeOfDay(hour: 1, minute: 10),
      );
      await _enterMinutes(tester, timeDialog, '45');
      await _finishPicker(tester, timeDialog, 'Cancel');
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(find.text('01:10'), findsOneWidget);

      await _tapMeetingField(tester, 'meeting-time');
      await _enterMinutes(tester, timeDialog, '45');
      await _finishPicker(tester, timeDialog, 'OK');
      expect(find.text('Nov 20, 2026'), findsOneWidget);
      expect(find.text('01:45'), findsOneWidget);
      expect(tester.widget<TextField>(place).controller!.text, '  Cafe  ');

      await _tapMeetingField(tester, 'meeting-send');
      final sent = server.sent.singleWhere(
        (request) => request.path.endsWith('/meeting/proposals'),
      );
      expect(sent.json, {
        'location': 'Cafe',
        'time': changed.toIso8601String(),
      });
      expect(find.text('Proposal sent.'), findsOneWidget);
      expect(find.text('Current meeting'), findsOneWidget);
      expect(find.text('Place: Library'), findsOneWidget);
      expect(find.text('Your proposal'), findsOneWidget);
      expect(find.text('Place: Cafe'), findsOneWidget);
      expect(
        find.text('Waiting for the other participant to respond'),
        findsOneWidget,
      );
    });
  });

  testWidgets('a time earlier today is rejected by the proposal form', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 16, 15, 30);
    var submitted = false;
    await withClock(Clock.fixed(now), () async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: MeetingProposalForm(
                initialTime: now.add(const Duration(minutes: 10)),
                timezone: 'Europe/Moscow',
                city: 'Moscow',
                onSubmit: (_, _) => submitted = true,
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byKey(const Key('meeting-place')), 'Library');
      final timeDialog = find.byType(TimePickerDialog);
      await _tapMeetingField(tester, 'meeting-time');
      await _enterMinutes(tester, timeDialog, '15');
      await _finishPicker(tester, timeDialog, 'OK');
      expect(find.text('18:15'), findsOneWidget);
      await _tapMeetingField(tester, 'meeting-send');
      expect(find.text("The time can't be in the past."), findsOneWidget);
      expect(submitted, isFalse);
    });
  });

  testWidgets('confirming unchanged fields preserves a repeated instant', (
    tester,
  ) async {
    final initial = DateTime.utc(2026, 10, 25, 1, 30, 45, 123);
    final now = DateTime.utc(2026, 10, 24);
    DateTime? submitted;
    await withClock(Clock.fixed(now), () async {
      await _pumpBerlinProposal(tester, initial, (time) => submitted = time);
      expect(find.text('Berlin · UTC+1'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('meeting-place')), 'Library');
      await _tapMeetingField(tester, 'meeting-date');
      await _finishPicker(tester, find.byType(DatePickerDialog), 'OK');
      await _tapMeetingField(tester, 'meeting-time');
      await _finishPicker(tester, find.byType(TimePickerDialog), 'OK');
      await _tapMeetingField(tester, 'meeting-send');
      expect(submitted, initial);

      await _tapMeetingField(tester, 'meeting-date');
      await tester.tap(find.text('26'));
      await _finishPicker(tester, find.byType(DatePickerDialog), 'OK');
      await _tapMeetingField(tester, 'meeting-send');
      expect(submitted, DateTime.utc(2026, 10, 26, 1, 30, 45, 123));
    });
  });

  testWidgets('a DST gap cannot submit the previous UTC instant', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 3, 27);
    final initial = DateTime.utc(2026, 3, 28, 1, 30);
    final submissions = <DateTime>[];
    await withClock(Clock.fixed(now), () async {
      await _pumpBerlinProposal(tester, initial, submissions.add);
      await tester.enterText(find.byKey(const Key('meeting-place')), 'Library');

      await _tapMeetingField(tester, 'meeting-date');
      await tester.tap(find.text('29'));
      await _finishPicker(tester, find.byType(DatePickerDialog), 'OK');
      final l = AppLocalizations.of(
        tester.element(find.byType(MeetingProposalForm)),
      );
      expect(find.text(l.cityTimeDoesNotExist), findsOneWidget);
      await _tapMeetingField(tester, 'meeting-send');
      expect(submissions, isEmpty);
      expect(find.text('Mar 29, 2026'), findsOneWidget);
      expect(find.text('02:30'), findsOneWidget);

      final timeDialog = find.byType(TimePickerDialog);
      await _tapMeetingField(tester, 'meeting-time');
      await _finishPicker(tester, timeDialog, 'Cancel');
      expect(find.text(l.cityTimeDoesNotExist), findsOneWidget);
      await _tapMeetingField(tester, 'meeting-time');
      await _finishPicker(tester, timeDialog, 'OK');
      expect(find.text(l.cityTimeDoesNotExist), findsOneWidget);
      await _tapMeetingField(tester, 'meeting-send');
      expect(submissions, isEmpty);

      await _tapMeetingField(tester, 'meeting-time');
      await tester.tap(find.byTooltip('Switch to text input mode'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: timeDialog, matching: find.byType(TextField)).first,
        '3',
      );
      await _finishPicker(tester, timeDialog, 'OK');
      expect(find.text(l.cityTimeDoesNotExist), findsNothing);
      expect(find.text('Berlin · UTC+2'), findsOneWidget);
      await _tapMeetingField(tester, 'meeting-send');
      expect(submissions, [DateTime.utc(2026, 3, 29, 1, 30)]);
    });
  });

  testWidgets('the Android accessibility nodes pair labels with controls', (
    tester,
  ) async {
    await _pumpBerlinProposal(
      tester,
      DateTime.utc(2026, 10, 25, 1, 30),
      (_) {},
      locale: const Locale('ru'),
    );

    final place = find.byKey(const Key('meeting-place'));
    await tester.enterText(place, 'Библиотека');
    await tester.pumpAndSettle();
    final placeNode = tester.getSemantics(place).getSemanticsData();
    expect(placeNode.label, 'Место встречи');
    expect(placeNode.value, 'Библиотека');
    expect(placeNode.flagsCollection.isTextField, isTrue);
    expect(placeNode.hasAction(SemanticsAction.setText), isTrue);

    for (final (key, label) in [
      ('meeting-date', 'Дата'),
      ('meeting-time', 'Время'),
    ]) {
      final button = find.byKey(Key(key));
      final value = tester.widget<Text>(
        find.descendant(of: button, matching: find.byType(Text)),
      );
      final node = tester.getSemantics(button).getSemanticsData();
      expect(node.label, '$label\n${value.data}');
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.hasAction(SemanticsAction.tap), isTrue);
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('the participant can withdraw the interaction', (tester) async {
    english(tester);
    final scheduled = futureAt(15);
    final server = meetingServer(
      participation: () => participationJson(
        meeting: meetingJson(
          scheduledAt: scheduled.toIso8601String(),
          location: 'Library',
          scheduledBy: 'other',
        ),
      ),
      onTransition: (_) => jsonBody(200, {
        ...interactionJson(),
        'participant_id': userJson['id'],
        'status': 'cancelled',
      }),
    );
    await openMeeting(tester, server);
    await tester.tap(find.byKey(const Key('meeting-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Cancel the interaction?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
    await tester.pumpAndSettle();
    final sent = server.sent.singleWhere(
      (request) => request.path.endsWith('/transition'),
    );
    expect(sent.json, {'status': 'cancelled'});
    expect(find.byType(MeetingScreen), findsNothing);
  });
}

Future<void> _pumpBerlinProposal(
  WidgetTester tester,
  DateTime initial,
  ValueChanged<DateTime> onSubmit, {
  Locale locale = const Locale('en'),
}) => tester.pumpWidget(
  MaterialApp(
    locale: locale,
    theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: SingleChildScrollView(
        child: MeetingProposalForm(
          initialTime: initial,
          timezone: 'Europe/Berlin',
          city: 'Berlin',
          onSubmit: (time, _) => onSubmit(time),
          onCancel: () {},
        ),
      ),
    ),
  ),
);

Future<void> _tapMeetingField(WidgetTester tester, String key) async {
  final field = find.byKey(Key(key));
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
}

Future<void> _finishPicker(
  WidgetTester tester,
  Finder dialog,
  String action,
) async {
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: dialog, matching: find.text(action)));
  await tester.pumpAndSettle();
}

Future<void> _enterMinutes(
  WidgetTester tester,
  Finder timeDialog,
  String minutes,
) async {
  await tester.tap(find.byTooltip('Switch to text input mode'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(of: timeDialog, matching: find.byType(TextField)).last,
    minutes,
  );
}

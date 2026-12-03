import 'dart:convert';

import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/time/city_time.dart';
import 'package:campus/src/core/widgets/city_date_time_picker.dart';
import 'package:campus/src/features/listings/application/help_config.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/presentation/help_screen.dart';
import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'help_fixtures.dart';

void english(WidgetTester tester) {
  tester.platformDispatcher.localesTestValue = const [Locale('en')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

/// A tall screen: the request, its applications and the form all fit.
void tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String transitionedId(RequestOptions options) {
  final parts = options.path.split('/');
  return parts[parts.indexOf('interactions') + 1];
}

String requestStatus(RequestOptions options) =>
    (jsonDecode(options.data! as String) as Map<String, Object?>)['status']!
        as String;

FakeHttpAdapter helpServer({
  Map<String, Object?>? listing,
  List<Map<String, Object?>> incoming = const [],
  List<Map<String, Object?>> participations = const [],
  ResponseBody Function()? onIncoming,
  ResponseBody Function(RequestOptions options)? onPublish,
  ResponseBody Function(RequestOptions options)? onRespond,
  ResponseBody Function(RequestOptions options)? onTransition,
}) {
  final item = listing ?? helpListingJson(author: 'other');
  return FakeHttpAdapter(
    feed: pageJson([item]),
    categories: helpCategoriesJson,
    photos: const {'items': []},
  )..route((options) {
    if (options.path.endsWith('/token/refresh')) {
      return jsonBody(200, tokensJson(1));
    }
    if (options.method == 'GET' &&
        options.path == '/api/v1/listings/reservations/mine') {
      return jsonBody(200, pageJson(participations));
    }
    if (options.method == 'GET' && options.path.endsWith('/events')) {
      return jsonBody(200, pageJson([]));
    }
    if (options.method == 'GET' && options.path.endsWith('/interactions')) {
      return onIncoming?.call() ?? jsonBody(200, pageJson(incoming));
    }
    if (options.method == 'POST' && options.path.endsWith('/responses')) {
      return (onRespond ?? (_) => jsonBody(201, helpInteractionJson()))(
        options,
      );
    }
    if (options.method == 'POST' &&
        options.path == '/api/v1/listings/help-requests') {
      return (onPublish ??
          (_) => jsonBody(201, helpListingJson(author: 'author')))(options);
    }
    if (options.method == 'POST' && options.path.endsWith('/transition')) {
      if (onTransition != null) return onTransition(options);
      final id = transitionedId(options);
      final status = requestStatus(options);
      final application = incoming.firstWhere(
        (item) => item['id'] == id,
        orElse: () => helpInteractionJson(id: id),
      );
      application['status'] = status;
      application['executor'] = status == 'accepted';
      if (status == 'accepted') {
        item['status'] = 'busy';
        item['help_executor_name'] = application['participant_name'];
      }
      if (status == 'cancelled') {
        item['status'] = 'active';
        item.remove('help_executor_name');
        application['executor'] = false;
      }
      return jsonBody(200, application);
    }
    return jsonBody(200, item);
  });
}

void main() {
  testWidgets('an offline help draft restores its location and deadline', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final store = InMemoryItemDraftStore();
    final server = helpServer();

    Future<void> openOfflineEditor() async {
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [itemDraftStoreProvider.overrideWithValue(store)],
      );
      await tapVisible(tester, find.byKey(const Key('shell-create')));
      await tapVisible(tester, find.byKey(const Key('create-/help/new')));
      container.read(networkStatusProvider.notifier).unreachable();
      await tester.pumpAndSettle();
    }

    await openOfflineEditor();
    final deadline = find.byKey(const Key('help-deadline'));
    final date = tester.widget<CityDateTimePicker>(deadline).value;
    await tester.enterText(find.byKey(const Key('help-title')), 'Move a couch');
    await tester.enterText(
      find.byKey(const Key('help-location')),
      'Main library',
    );
    await tapVisible(tester, find.byKey(const Key('service-save-draft')));
    expect(find.byType(CreateHelpScreen), findsNothing);
    expect(
      server.sent.where((r) => r.path.endsWith('/help-requests')),
      isEmpty,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await openOfflineEditor();
    expect(find.widgetWithText(TextFormField, 'Move a couch'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Main library'), findsOneWidget);
    expect(
      tester.widget<CityDateTimePicker>(deadline).value.isAtSameMomentAs(date),
      isTrue,
    );
  });

  testWidgets('a help request is published with a default deadline', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    var attempts = 0;
    final server = helpServer(
      onPublish: (_) => ++attempts == 1
          ? problemBody(422, 'help_deadline_invalid')
          : jsonBody(201, helpListingJson(author: 'author')),
    );
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
      overrides: [
        helpConfigProvider.overrideWithValue(
          const HelpConfig(listingLifetimeDays: 10),
        ),
      ],
    );
    await tester.tap(find.byKey(const Key('shell-create')));
    await tester.pumpAndSettle();
    final action = find.byKey(const Key('create-/help/new'));
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byType(CreateHelpScreen), findsOneWidget);

    final today = tz.TZDateTime.from(
      clock.now(),
      cityLocation('Europe/Moscow'),
    );
    final firstDate = DateTime(today.year, today.month, today.day);
    final deadline = find.byKey(const Key('help-deadline'));
    final picker = tester.widget<CityDateTimePicker>(deadline);
    expect(picker.firstDate, firstDate);
    expect(picker.lastDate, firstDate.add(const Duration(days: 10)));
    expect(picker.value.isAfter(clock.now()), isTrue);

    await tapVisible(tester, find.byKey(const Key('help-category')));
    await tester.tap(find.text('Items').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('help-title')),
      'Help to move a couch',
    );
    await tester.enterText(
      find.byKey(const Key('help-description')),
      'Two floors, no elevator.',
    );
    await tester.enterText(
      find.byKey(const Key('help-location')),
      'Main library',
    );
    final renderedDeadline = tester
        .widget<Text>(
          find.descendant(of: deadline, matching: find.byType(Text)).first,
        )
        .data!;
    await tapVisible(tester, find.text('Preview'));
    final preview = find.byType(AlertDialog);
    expect(
      find.descendant(of: preview, matching: find.text(renderedDeadline)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: preview, matching: find.text('Main library')),
      findsOneWidget,
    );
    expect(attempts, 0);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    final publish = find.byKey(const Key('help-publish'));
    await tapVisible(tester, publish);
    expect(find.byKey(const Key('help-deadline-error')), findsOneWidget);
    expect(find.text('Two floors, no elevator.'), findsOneWidget);
    await tapVisible(tester, publish);

    final requests = server.sent
        .where((request) => request.path == '/api/v1/listings/help-requests')
        .toList();
    expect(requests, hasLength(2));
    final sent = requests.last;
    expect(sent.json, requests.first.json);
    expect(sent.json['title'], 'Help to move a couch');
    expect(sent.json['description'], 'Two floors, no elevator.');
    expect(sent.json['category_id'], 'category-items');
    expect(sent.json['visibility'], 'city');
    expect(sent.json['audience'], 'students');
    expect(sent.json['help_location'], 'Main library');
    expect(
      DateTime.parse(sent.json['actual_until']! as String)
          .isAtSameMomentAs(picker.value),
      isTrue,
    );
    expect(sent.headers['Idempotency-Key'], isNotEmpty);
    expect(find.byType(CreateHelpScreen), findsNothing);
    expect(find.text('The help request has been published.'), findsOneWidget);
  });

  testWidgets('the author edits an uncategorized help listing', (tester) async {
    english(tester);
    tallScreen(tester);
    final item = helpListingJson()..['category_id'] = null;
    final server = helpServer(listing: item);
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tapVisible(tester, find.text(item['title']! as String));
    await tapVisible(tester, find.byKey(const Key('service-listing-edit')));
    expect(find.byKey(const Key('help-deadline')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('help-location')),
      'West entrance',
    );
    await tapVisible(tester, find.byKey(const Key('help-publish')));
    final edit = server.sent.singleWhere(
      (request) => request.method == 'PATCH',
    );
    expect(edit.json['help_location'], 'West entrance');
    expect(edit.json, isNot(contains('actual_until')));
    expect(edit.json, isNot(contains('category_id')));
    expect(find.text('Changes saved'), findsOneWidget);
  });

  testWidgets('the author selects an executor and keeps the reserve', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final applications = [
      helpInteractionJson(participant: 'first', participantName: 'Dana'),
      helpInteractionJson(
        id: 'request-2',
        participant: 'second',
        participantName: 'Egor',
      ),
    ];
    final listing = helpListingJson();
    final server = helpServer(listing: listing, incoming: applications);
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.text('Help to move a couch'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-select-request-1')), findsOneWidget);
    expect(find.byKey(const Key('help-select-request-2')), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('help-select-request-1')));
    expect(
      server.sent
          .singleWhere(
            (request) => request.path.endsWith('/request-1/transition'),
          )
          .json['status'],
      'accepted',
    );
    expect(find.byKey(const Key('help-executor-request-1')), findsOneWidget);
    expect(find.text('Executor: Dana'), findsOneWidget);
    expect(find.byKey(const Key('help-reserve-request-2')), findsOneWidget);
    expect(find.text('The executor has been selected.'), findsOneWidget);
    expect(find.byKey(const Key('help-select-request-2')), findsNothing);

    // The executor refuses: the server releases the request to the reserve.
    applications[0]['status'] = 'cancelled';
    applications[0]['executor'] = false;
    listing['status'] = 'active';
    listing.remove('help_executor_name');
    final refreshed = tester
        .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
        .show();
    await tester.pumpAndSettle();
    await refreshed;

    expect(find.text('Executor: Dana'), findsNothing);
    expect(find.byKey(const Key('help-select-request-2')), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('help-select-request-2')));
    expect(
      server.sent
          .singleWhere(
            (request) => request.path.endsWith('/request-2/transition'),
          )
          .json['status'],
      'accepted',
    );
    expect(find.byKey(const Key('help-executor-request-2')), findsOneWidget);
    expect(find.text('Executor: Egor'), findsOneWidget);
    expect(find.text('Executor: Dana'), findsNothing);
  });

  testWidgets('the detail shows the executor when responses fail to load', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final server = helpServer(
      listing: helpListingJson(status: 'busy')..['help_executor_name'] = 'Dana',
      onIncoming: () => problemBody(403, 'listing_forbidden'),
    );
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.text('Help to move a couch'));
    await tester.pumpAndSettle();

    expect(find.text('Executor: Dana'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(
      server.sent.any((request) => request.path.endsWith('/interactions')),
      isTrue,
    );
  });

  testWidgets(
    'the author can decline a response without choosing an executor',
    (tester) async {
      english(tester);
      tallScreen(tester);
      final server = helpServer(
        listing: helpListingJson(),
        incoming: [
          helpInteractionJson(participant: 'first', participantName: 'Dana'),
          helpInteractionJson(
            id: 'request-2',
            participant: 'second',
            participantName: 'Egor',
          ),
        ],
      );
      await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
      await tester.tap(find.text('Help to move a couch'));
      await tester.pumpAndSettle();

      await tapVisible(tester, find.byKey(const Key('help-reject-request-1')));
      final sent = server.sent.singleWhere(
        (request) => request.path.endsWith('/request-1/transition'),
      );
      expect(sent.json['status'], 'rejected');
      expect(sent.headers['Idempotency-Key'], isNotEmpty);
      expect(find.text('The author rejected the request.'), findsOneWidget);
      expect(find.byKey(const Key('help-select-request-1')), findsNothing);
      expect(find.byKey(const Key('help-select-request-2')), findsOneWidget);
    },
  );

  testWidgets('concurrent selection prompts the author to refresh', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final listing = helpListingJson();
    final first = helpInteractionJson(
      participant: 'first',
      participantName: 'Dana',
    );
    final second = helpInteractionJson(
      id: 'request-2',
      participant: 'second',
      participantName: 'Egor',
    );
    final server = helpServer(
      listing: listing,
      incoming: [first, second],
      onTransition: (_) {
        listing['status'] = 'busy';
        second['status'] = 'accepted';
        second['executor'] = true;
        return problemBody(409, 'listing_conflict');
      },
    );
    await tester.pumpCampusApp(InMemorySettingsRepository(), adapter: server);
    await tester.tap(find.text('Help to move a couch'));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.byKey(const Key('help-select-request-1')));
    expect(find.textContaining('The responses changed'), findsOneWidget);
    final otherAction = find.descendant(
      of: find.byKey(const Key('help-select-request-2')),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(otherAction).onPressed, isNull);

    await tapVisible(tester, find.text('Refresh request'));
    expect(find.byKey(const Key('help-executor-request-2')), findsOneWidget);
    expect(find.byKey(const Key('help-reserve-request-1')), findsOneWidget);
    expect(find.text('Executor selected'), findsOneWidget);
    expect(find.byKey(const Key('help-select-request-1')), findsNothing);
    expect(
      server.sent.where((request) => request.path.endsWith('/transition')),
      hasLength(1),
    );
  });

  testWidgets('a respondent applies and sees the reserve notice', (
    tester,
  ) async {
    english(tester);
    tallScreen(tester);
    final listing = helpListingJson(author: 'other');
    final participations = <Map<String, Object?>>[];
    final server = helpServer(
      listing: listing,
      participations: participations,
      onRespond: (_) {
        final application = helpInteractionJson();
        participations
          ..clear()
          ..add(helpParticipationJson());
        return jsonBody(201, application);
      },
    );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    await tester.tap(find.text('Help to move a couch'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-respond')), findsOneWidget);

    await tapVisible(tester, find.byKey(const Key('help-respond')));
    expect(
      server.sent.where((request) => request.path.endsWith('/responses')),
      isNotEmpty,
    );
    expect(find.text('Response sent.'), findsOneWidget);
    expect(
      find.text('Your response is waiting for the author.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('help-respond')), findsNothing);

    // Another respondent becomes the executor; this one stays in reserve.
    listing['status'] = 'busy';
    participations
      ..clear()
      ..add(helpParticipationJson(listingStatus: 'busy'));
    container
      ..invalidate(listingProvider('listing-1'))
      ..invalidate(listingParticipationProvider('listing-1'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('help-reserve-request-1')), findsOneWidget);
    expect(
      find.text('An executor is already selected; you remain in the reserve.'),
      findsOneWidget,
    );

    // The same notice is visible in "My participation".
    container.read(appRouterProvider).go(AppRoutes.tasks);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My participation'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-reserve-request-1')), findsOneWidget);
  });
}

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/disputes/presentation/dispute_attachments.dart';
import 'package:campus/src/features/disputes/presentation/dispute_form.dart';
import 'package:campus/src/features/disputes/presentation/dispute_labels.dart';
import 'package:campus/src/features/disputes/presentation/dispute_screen.dart';
import 'package:campus/src/features/disputes/presentation/interaction_disputes.dart';
import 'package:campus/src/features/listings/presentation/interaction_timeline_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/fixtures.dart';
import '../listings/photo_fixtures.dart';
import 'fixtures.dart';

final listing = ListingOutput.fromJson({
  ...listingJson(kind: 'loan', authorName: 'Аня Морозова'),
  'title': 'Настольная лампа',
});

Future<void> pumpFlow(
  WidgetTester tester,
  FakeHttpAdapter adapter, {
  String initialLocation = '/',
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  Widget? home,
  Future<void> Function()? reloadSubject,
  List<Override> overrides = const [],
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body:
              home ??
              Center(
                child: TextButton(
                  onPressed: () => openDisputeForm(
                    context,
                    listing: listing,
                    interactionId: 'request-1',
                    kind: DisputeKind.notReturned,
                    reloadSubject: reloadSubject ?? () async {},
                  ),
                  child: const Text('Start dispute'),
                ),
              ),
        ),
      ),
      GoRoute(
        path: '/disputes/:id',
        builder: (_, state) => DisputeScreen(
          id: state.pathParameters['id']!,
          opened: state.extra as DisputeDetailOut?,
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...apiOverrides(adapter: adapter),
        ...overrides,
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        theme: CampusTheme.build(PaletteId.lavender, brightness),
        debugShowCheckedModeBanner: false,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> send(WidgetTester tester) async {
  final submit = find.byKey(const Key('dispute-submit'));
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

List<SentRequest> openings(FakeHttpAdapter adapter) => [
  for (final request in adapter.sent)
    if (request.method == 'POST' && request.path == '/api/v1/disputes') request,
];

void main() {
  testWidgets('shows the server refusal and preserves the draft', (
    tester,
  ) async {
    var reloaded = 0;
    final adapter = FakeHttpAdapter()
      ..route((options) => problemBody(403, 'dispute_forbidden'));
    await pumpFlow(tester, adapter, reloadSubject: () async => reloaded++);
    await tester.tap(find.text('Start dispute'));
    await tester.pumpAndSettle();
    await send(tester);
    expect(
      find.text('Describe why you are opening a dispute.'),
      findsOneWidget,
    );
    expect(openings(adapter), isEmpty);

    await tester.enterText(
      find.byKey(const Key('dispute-reason')),
      'The item was returned.',
    );
    await send(tester);
    expect(
      find.text('You do not have access to this dispute.'),
      findsOneWidget,
    );
    expect(find.text('The item was returned.'), findsOneWidget);
    expect(openings(adapter), hasLength(1));
    expect(reloaded, 1);
  });

  testWidgets('a lost response can be retried and the decision refreshes', (
    tester,
  ) async {
    var offline = true;
    var resolved = false;
    final applied = <Object?>{};
    final adapter = FakeHttpAdapter()
      ..route((options) {
        switch (options.path) {
          case '/api/v1/disputes' when options.method == 'POST':
            final newCase = applied.add(options.headers['Idempotency-Key']);
            if (offline) {
              throw DioException.connectionError(
                requestOptions: options,
                reason: 'Lost response',
              );
            }
            return jsonBody(newCase ? 201 : 200, disputeJson());
          case '/api/v1/disputes/dispute-1':
            return jsonBody(200, disputeJson(resolved: resolved));
          case '/api/v1/listings/listing-1':
            return jsonBody(200, listing.toJson());
          default:
            return problemBody(404, 'not_found');
        }
      });
    await pumpFlow(tester, adapter);
    await tester.tap(find.text('Start dispute'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('dispute-reason')),
      '  I returned it the next day.  ',
    );
    await send(tester);
    expect(
      find.text(lookupAppLocalizations(const Locale('en')).errorNetwork),
      findsOneWidget,
    );
    expect(openings(adapter), hasLength(4));

    offline = false;
    await send(tester);
    expect(find.text('Under review'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('suspended by a dispute'), findsOneWidget);
    expect(applied, hasLength(1));
    expect(openings(adapter), hasLength(5));
    expect(openings(adapter).map((request) => request.json['reason']).toSet(), {
      'I returned it the next day.',
    });

    resolved = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('Decision made'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
    expect(find.text('removed'), findsOneWidget);
    expect(find.textContaining('17:14'), findsOneWidget);
    expect(
      find.text('The return was confirmed in the conversation.'),
      findsOneWidget,
    );
  });

  testWidgets('maps a server-closed window in Russian', (tester) async {
    final adapter = FakeHttpAdapter()
      ..route((options) => problemBody(409, 'dispute_closed'));
    await pumpFlow(tester, adapter, locale: const Locale('ru'));
    await tester.tap(find.text('Start dispute'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('dispute-reason')),
      'Я вернул вещь.',
    );
    await send(tester);
    expect(find.text('Срок подачи спора истёк.'), findsOneWidget);
    expect(openings(adapter), hasLength(1));
  });

  testWidgets('RU at 200% retries uploads and fetches the private attachment', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final photos = PhotoServer(verdicts: {'file-1': null});
    final picker = FakePhotoPicker(files: [photoFile('a.png')]);
    final images = <String>[];
    final memoryImage = MemoryImage(transparentPng);
    final payload = disputeJson(attachmentFileIds: ['file-2']);
    const attachmentPath = '/api/v1/disputes/dispute-1/attachments/file-2';
    var rejectSubmission = true;
    var denyAttachment = true;
    final grant = photoJson('file-2');
    final adapter = FakeHttpAdapter()
      ..route((options) {
        return switch (options.path) {
          '/api/v1/disputes' when rejectSubmission => problemBody(
            422,
            'dispute_attachments_invalid',
          ),
          '/api/v1/disputes' => jsonBody(201, payload),
          '/api/v1/disputes/dispute-1' => jsonBody(200, payload),
          '/api/v1/listings/listing-1' => jsonBody(200, listing.toJson()),
          attachmentPath when denyAttachment => problemBody(404, 'not_found'),
          attachmentPath => jsonBody(200, grant),
          _ => photos.handle(options) ?? problemBody(404, 'not_found'),
        };
      });
    final l = lookupAppLocalizations(const Locale('ru'));
    Future<void> tapKey(String name) async {
      final finder = find.byKey(Key(name));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
    }

    await pumpFlow(
      tester,
      adapter,
      locale: const Locale('ru'),
      size: const Size(360, 800),
      overrides: [
        photoConfigProvider.overrideWithValue(testPhotoConfig),
        photoPickerProvider.overrideWithValue(picker),
        disputePhotoImageFactoryProvider.overrideWithValue((url) {
          images.add(url);
          return memoryImage;
        }),
      ],
    );
    await tester.tap(find.text('Start dispute'));
    await tester.pumpAndSettle();
    expect(find.text(l.disputeAttachments), findsOneWidget);
    final reason = find.byKey(const Key('dispute-reason'));
    await tester.ensureVisible(reason);
    await tester.enterText(reason, 'Я вернул вещь.');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tapKey('photo-gallery');
    await tester.pump();
    await tester.pump();
    expect(find.text(l.disputeAttachmentsWait), findsOneWidget);
    await send(tester);
    expect(openings(adapter), isEmpty);

    await tapKey('photo-retry-0');
    await tester.pumpAndSettle();
    expect(photos.storagePosts, hasLength(1));
    await send(tester);
    expect(find.text(l.disputeAttachmentsInvalid), findsOneWidget);
    expect(find.text('Я вернул вещь.'), findsOneWidget);
    expect(find.byKey(const Key('photo-remove-0')), findsOneWidget);

    rejectSubmission = false;
    await send(tester);
    final [first, retry] = openings(adapter);
    expect(first.json['attachment_file_ids'], ['file-2']);
    expect(retry.json, first.json);
    expect(retry.headers['Idempotency-Key'], first.headers['Idempotency-Key']);
    expect(photos.storagePosts, hasLength(1));

    List<SentRequest> reads() => adapter.sent
        .where((request) => request.path == attachmentPath)
        .toList();
    expect(reads(), isEmpty);
    await tapKey('dispute-attachment-0');
    await tester.pumpAndSettle();
    expect(find.text(l.disputeAttachmentUnavailable), findsOneWidget);
    expect(images, isEmpty);

    denyAttachment = false;
    await tester.tap(find.widgetWithText(TextButton, l.errorRetry));
    await tester.pumpAndSettle();
    expect(reads().map((request) => request.method), ['GET', 'GET']);
    expect(images, [grant['url']]);
    bool cached() =>
        tester.binding.imageCache.statusForKey(memoryImage).tracked;
    expect(cached(), isTrue);

    final closeLabel = MaterialLocalizations.of(
      tester.element(find.byType(AlertDialog)),
    ).closeButtonLabel;
    await tester.tap(find.widgetWithText(TextButton, closeLabel));
    await tester.pumpAndSettle();
    expect(cached(), isFalse);

    denyAttachment = true;
    await tapKey('dispute-attachment-0');
    await tester.pumpAndSettle();
    expect(reads().map((request) => request.method), ['GET', 'GET', 'GET']);
    expect(find.text(l.disputeAttachmentUnavailable), findsOneWidget);
    expect(images, [grant['url']]);
    expect(cached(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a foreign case has no attachment actions or grants', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..route((_) => problemBody(403, 'dispute_forbidden'));
    await pumpFlow(tester, adapter, initialLocation: '/disputes/dispute-1');
    expect(
      find.text('You do not have access to this dispute.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('dispute-attachment-0')), findsNothing);
    expect(
      adapter.sent.any((request) => request.path.contains('/attachments/')),
      isFalse,
    );
  });

  testWidgets('payment action uses the current share and server capability', (
    tester,
  ) async {
    var paymentId = 'old-share';
    var canDispute = true;
    final purchase = ListingOutput.fromJson(purchaseListingJson());
    final share = InteractionOutput.fromJson(purchaseShareJson());
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/shares/me/payment')) {
          return jsonBody(200, {
            'listing_id': purchase.id,
            'interaction_id': paymentId,
            'units': 1,
            'unit_price': '12.50',
            'amount': '12.50',
            'status': 'claimed',
            'claim': null,
            'can_claim': false,
            'can_respond': false,
            'can_dispute': canDispute,
            'server_time': '2027-01-20T12:00:00Z',
            'dispute_available_at': '2027-01-20T13:00:00Z',
            'dispute_closes_at': '2027-01-27T13:00:00Z',
          });
        }
        return jsonBody(200, pageJson([]));
      });
    final entry = InteractionDisputes(
      listing: purchase,
      interactionId: share.id,
      isPurchaseParticipant: true,
    );
    final action = find.byKey(const Key('payment-open-dispute'));
    await pumpFlow(tester, adapter, home: entry);
    expect(action, findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(InteractionDisputes)),
    );
    paymentId = share.id;
    canDispute = false;
    container.invalidate(paymentDisputeStateProvider(purchase.id));
    await tester.pumpAndSettle();
    expect(action, findsNothing);
    expect(find.textContaining('16:00'), findsOneWidget);
    canDispute = true;
    container.invalidate(paymentDisputeStateProvider(purchase.id));
    await tester.pumpAndSettle();
    expect(action, findsOneWidget);
  });

  testWidgets('opens the points dispute form only with server eligibility', (
    tester,
  ) async {
    final service = ListingOutput.fromJson(listingJson(kind: 'help'));
    String? deadline;
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path.endsWith('/points-eligibility')) {
          return jsonBody(200, {'closes_at': deadline});
        }
        return jsonBody(200, pageJson([]));
      });
    await pumpFlow(
      tester,
      adapter,
      home: InteractionDisputes(
        listing: service,
        interactionId: 'help-1',
        isPurchaseParticipant: false,
        completedService: true,
      ),
    );
    final action = find.byKey(const Key('points-open-dispute'));
    expect(action, findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(InteractionDisputes)),
    );
    deadline = '2027-01-27T13:00:00Z';
    final eligibility = pointsDisputeEligibilityProvider((
      service.id,
      'help-1',
    ));
    container.invalidate(eligibility);
    await tester.pumpAndSettle();
    final request = adapter.sent.lastWhere(
      (request) => request.path.endsWith('/points-eligibility'),
    );
    expect(request.query, {
      'listing_id': service.id,
      'interaction_id': 'help-1',
    });
    expect(find.text('Dispute amount'), findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('Points amount'), findsOneWidget);
    expect(find.byKey(const Key('dispute-submit')), findsOneWidget);
  });

  test('labels the monthly cap and explains a limited refund', () {
    final l = lookupAppLocalizations(const Locale('en'));
    final event = EventOutput.fromJson({
      'id': 'event-1',
      'interaction_id': 'help-1',
      'waitlist_entry_id': null,
      'actor_id': null,
      'previous_status': 'accepted',
      'reason': 'points_monthly_limit',
      'stage': null,
      'details': null,
      'via_assistant': false,
      'offline_qr': false,
      'version': 1,
      'action': 'points_monthly_limit',
      'status': 'completed',
      'created_at': '2027-01-21T13:00:00Z',
    });
    expect(timelineAction(l, event), 'Monthly points limit applied');
    expect(
      pointsDecisionDetails(l, {
        'requested_units': 4,
        'refunded_units': 1,
        'limit': 'points_balance_floor',
      }),
      [
        'Points refunded: 0.5 of 2',
        'The available balance limited the refund.',
      ],
    );
  });

  test('routes dispute notifications to the participant case', () {
    expect(
      notificationRoute('moderation.decided', {
        'dispute_id': 'dispute-1',
        'listing_id': 'listing-1',
      }),
      '/disputes/dispute-1',
    );
    expect(
      notificationRoute('moderation.decided', {'listing_id': 'listing-1'}),
      isNull,
    );
  });
}

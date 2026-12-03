import 'package:campus/src/core/api/generated/campus_api.dart'
    show ListingStatus;
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/features/qr/presentation/confirmation_code_screen.dart';
import 'package:campus/src/features/qr/presentation/offline_qr_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import 'fixtures.dart';
import 'purchase_widget_test.dart';

const shareId = 'share-payment';
final serverEpoch = DateTime.utc(2030, 5, 20, 14);
const listingPath = '/listings/purchase-1';
const paymentPath = '$listingPath/purchase-payment';

class PaymentBackend extends FakePurchaseBackend {
  PaymentBackend({this.started = true, this.status})
    : super(stage: 'fixed', fixedUnits: 2, unitPrice: '8.50') {
    title = 'Бумага для печати';
    seedShare(participantId, id: shareId, units: 2);
  }

  DateTime now = serverEpoch;
  bool started;
  String? status;
  int version = 1;
  int claimVersion = 1;
  String? priceReason;
  DateTime? withdrawalUntil;
  DateTime disputeAt = serverEpoch.add(const Duration(hours: 24));
  DateTime? pickupAt;
  String? pickupLocation;
  bool allowDispute = true;
  bool failDecisionAsStale = false;
  bool failPriceOffline = false;
  bool failPaymentRead = false;
  bool cancelled = false;
  bool issued = false;
  bool longName = false;

  bool get freeLeave => withdrawalUntil?.isAfter(now) ?? false;

  @override
  Map<String, Object?> listing() => {
    ...super.listing(),
    'version': version,
    'purchase_payment_started': started,
    'status': cancelled ? ListingStatus.cancelled.toJson() : 'active',
  };

  @override
  Map<String, Object?> share(String participant) => {
    ...super.share(participant),
    if (longName) 'participant_name': 'Александра Константинопольская',
    if (status == 'confirmed') 'stage': 'paid',
    if (issued) ...{'status': 'completed', 'completion_method': 'qr'},
  };

  @override
  Map<String, Object?> composition() => {
    ...super.composition(),
    'pickup_at': pickupAt?.toIso8601String(),
    'pickup_location': pickupLocation,
  };

  Map<String, Object?> payment() => {
    'listing_id': id,
    'interaction_id': shareId,
    'units': 2,
    'unit_price': unitPrice,
    'amount': amountOf(unitPrice, 2),
    'status': status,
    'claim': status == null
        ? null
        : {
            'id': 'claim-$claimVersion',
            'status': status,
            'claimed_at': serverEpoch.toIso8601String(),
            'responded_at': status == 'claimed' ? null : now.toIso8601String(),
            'responded_by_id': status == 'claimed' ? null : author,
            'version': claimVersion,
          },
    'can_claim':
        viewer != author &&
        started &&
        !cancelled &&
        (status == null || status == 'rejected'),
    'can_respond': viewer == author && !cancelled && status == 'claimed',
    'can_dispute':
        viewer != author &&
        status == 'claimed' &&
        allowDispute &&
        !now.isBefore(disputeAt),
    'dispute_available_at': status == 'claimed'
        ? disputeAt.toIso8601String()
        : null,
    'dispute_closes_at': status == 'claimed'
        ? disputeAt.add(const Duration(days: 1)).toIso8601String()
        : null,
    'server_time': now.toIso8601String(),
  };

  @override
  ResponseBody reply(RequestOptions options) {
    final path = options.path;
    final method = options.method;
    final base = '/api/v1/listings/$id';
    if (path == '/api/v1/time') {
      return jsonBody(200, {
        'now': now.toIso8601String(),
        'qr_online_ttl': 30,
        'qr_offline_ttl': 180,
        'qr_clock_skew': 10,
      });
    }
    if (method == 'GET' && path == '$base/events' && priceReason != null) {
      return jsonBody(
        200,
        pageJson([
          {
            'id': 'price-1',
            'interaction_id': null,
            'waitlist_entry_id': null,
            'actor_id': author,
            'action': 'purchase_price_changed',
            'previous_status': null,
            'status': 'active',
            'version': version,
            'created_at': serverEpoch.toIso8601String(),
            'reason': priceReason,
            'stage': null,
            'details': {'withdrawal_until': withdrawalUntil!.toIso8601String()},
            'via_assistant': false,
            'offline_qr': false,
          },
        ]),
      );
    }
    if (path == '$base/interactions/$shareId/cancellation') {
      return jsonBody(
        200,
        interactionCancellationJson(
          late: !freeLeave,
          requiresApproval: !freeLeave,
        ),
      );
    }
    if (path == '$base/cancellation' && viewer == author) {
      return jsonBody(200, {
        ...listingCancellationJson(accepted: 1, required: true),
        'refunds_required': status == 'claimed' || status == 'confirmed',
      });
    }
    if (path == '$base/cancel' && method == 'POST') {
      cancelled = true;
      stage = 'cancelled';
      return jsonBody(200, listing());
    }
    if (path == '$base/purchase/actual-price' && method == 'PATCH') {
      if (failPriceOffline) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'fixture offline',
        );
      }
      final body = SentRequest(options).json;
      unitPrice = body['price_per_unit']! as String;
      priceReason = body['reason']! as String;
      version++;
      return jsonBody(200, listing());
    }
    if (path == '$base/purchase/payment' || path == '$base/purchase/pickup') {
      final body = SentRequest(options).json;
      pickupAt = DateTime.parse(body['time']! as String);
      pickupLocation = body['location']! as String;
      started = true;
      version++;
      return jsonBody(200, listing());
    }
    if (path == '$base/shares/me/payment/claims' && viewer != author) {
      status = 'claimed';
      claimVersion++;
      return jsonBody(201, payment());
    }
    if (path == '$base/shares/$shareId/payment/decision' && viewer == author) {
      if (failDecisionAsStale) {
        failDecisionAsStale = false;
        claimVersion++;
        return problemBody(409, 'purchase_payment_version_conflict');
      }
      status = SentRequest(options).json['approve'] == true
          ? 'confirmed'
          : 'rejected';
      return jsonBody(200, payment());
    }
    if (path == '$base/shares/me/payment' ||
        path == '$base/shares/$shareId/payment') {
      if (failPaymentRead) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'fixture offline',
        );
      }
      return jsonBody(200, payment());
    }
    if (path == '$base/shares/me' && issued) {
      return problemBody(404, 'not_found');
    }
    if (path == '$base/interactions') {
      return jsonBody(200, pageJson([share(participantId)]));
    }
    if (path == '/api/v1/listings/reservations/mine' &&
        viewer == participantId) {
      return jsonBody(
        200,
        pageJson([
          {
            ...share(participantId),
            'created_at': serverEpoch.toIso8601String(),
            'listing': listing(),
          },
        ]),
      );
    }
    return super.reply(options);
  }
}

Finder byKey(String key) => find.byKey(Key(key));

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void mobile(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 744);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.localesTestValue = const [Locale('ru')];
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

void main() {
  testWidgets(
    'owner retains the price draft on stale data and retries with the same key',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend(started: false);
      final server = serverFor(backend, organizerId);
      await openPurchase(tester, server);
      await tap(tester, byKey('purchase-edit-price'));
      await tester.enterText(byKey('purchase-actual-price'), '9,25');
      await tester.enterText(
        byKey('purchase-price-reason'),
        'New supplier quote',
      );
      backend.version++;
      await tap(tester, byKey('purchase-save-setup'));
      expect(find.textContaining('Your draft is still here'), findsOneWidget);
      expect(
        server.sent.where((r) => r.path.endsWith('/actual-price')),
        isEmpty,
      );
      await tap(tester, find.widgetWithText(TextButton, 'Refresh data').last);
      expect(
        tester
            .widget<TextFormField>(byKey('purchase-price-reason'))
            .controller!
            .text,
        'New supplier quote',
      );
      backend.failPriceOffline = true;
      await tap(tester, byKey('purchase-save-setup'));
      expect(find.text('New supplier quote'), findsOneWidget);
      backend.failPriceOffline = false;
      await tap(tester, byKey('purchase-save-setup'));
      final attempts = server.sent.where(
        (r) => r.path.endsWith('/actual-price'),
      );
      expect(attempts.length, greaterThan(1));
      expect(
        attempts.map((r) => r.headers['Idempotency-Key']).toSet(),
        hasLength(1),
      );
      expect(attempts.last.json, {
        'price_per_unit': '9.25',
        'reason': 'New supplier quote',
      });
      await tap(tester, byKey('purchase-setup-pickup'));
      await tap(tester, byKey('purchase-save-setup'));
      expect(find.text('Enter a meeting place.'), findsOneWidget);
      await tester.enterText(
        byKey('purchase-pickup-location'),
        'Campus reception',
      );
      await tap(tester, byKey('purchase-save-setup'));
      expect(backend.pickupAt, serverEpoch.add(const Duration(days: 1)));
      expect(find.text('Campus reception'), findsOneWidget);
      await tap(tester, byKey('purchase-setup-pickup'));
      await tester.enterText(byKey('purchase-pickup-location'), 'Library');
      await tap(tester, byKey('purchase-save-setup'));
      expect(find.text('Library'), findsOneWidget);
      expect(
        server.sent
            .lastWhere((r) => r.path.endsWith('/purchase/pickup'))
            .method,
        'PATCH',
      );
    },
  );

  testWidgets(
    'participant sees the server window, then switches to approval at expiry',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend(started: false)
        ..priceReason = 'New supplier quote'
        ..withdrawalUntil = serverEpoch.add(const Duration(minutes: 13));
      final server = serverFor(backend, participantId);
      await openPurchase(tester, server);
      expect(find.textContaining('New supplier quote'), findsOneWidget);
      expect(find.text('Amount: ₽17.00'), findsOneWidget);
      expect(find.textContaining('0 h 13 min'), findsOneWidget);
      expect(byKey('purchase-leave-without-penalty'), findsOneWidget);
      expect(byKey('purchase-request-leave'), findsNothing);
      backend.now = backend.withdrawalUntil!;
      await tester.pump(const Duration(minutes: 13));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('window to leave without penalty has closed'),
        findsOneWidget,
      );
      expect(byKey('purchase-leave-without-penalty'), findsNothing);
      expect(byKey('purchase-request-leave'), findsOneWidget);
      expect(byKey('purchase-edit-price'), findsNothing);
    },
  );

  testWidgets(
    'participant leaves without approval inside the repricing window',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend(started: false)
        ..priceReason = 'New supplier quote'
        ..withdrawalUntil = serverEpoch.add(const Duration(hours: 24));
      final server = serverFor(backend, participantId);
      await openPurchase(tester, server);
      await tap(tester, byKey('purchase-leave-without-penalty'));
      expect(
        server.sent.where(
          (r) => r.method == 'DELETE' && r.path.endsWith('/shares/me'),
        ),
        hasLength(1),
      );
      expect(server.sent.where((r) => r.path.contains('/withdrawal')), isEmpty);
    },
  );

  testWidgets(
    'payment dispute flag comes from a fresh server read at 24 hours',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend();
      final server = serverFor(backend, participantId);
      await open(tester, server, paymentPath);
      expect(byKey('purchase-confirm-$shareId'), findsNothing);
      await tap(tester, byKey('purchase-mark-paid'));
      expect(
        find.text('The organiser is checking your payment'),
        findsOneWidget,
      );
      final dispute = find.text('You can open a payment dispute');
      await tester.pump(const Duration(hours: 23, minutes: 59, seconds: 59));
      expect(dispute, findsNothing);
      backend.now = backend.disputeAt;
      backend.allowDispute = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(dispute, findsNothing);
      backend.allowDispute = true;
      await tap(tester, find.byTooltip('Refresh payment status'));
      expect(dispute, findsOneWidget);
      backend.failPaymentRead = true;
      await tap(tester, find.byTooltip('Refresh payment status'));
      expect(dispute, findsNothing);
      expect(
        find.text('The displayed payment status may be out of date.'),
        findsOneWidget,
      );
      backend.failPaymentRead = false;
      backend.status = 'rejected';
      await tap(tester, find.byTooltip('Refresh payment status'));
      expect(byKey('purchase-mark-paid'), findsOneWidget);
      await tap(tester, byKey('purchase-mark-paid'));
      expect(
        find.text('The organiser is checking your payment'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a fixed share keeps payment and dispute actions together', (
    tester,
  ) async {
    wide(tester);
    english(tester);
    final backend = PaymentBackend(status: 'claimed');
    backend.now = backend.disputeAt;
    final server = serverFor(backend, participantId);
    await openPurchase(tester, server);

    expect(byKey('purchase-payment-open'), findsOneWidget);
    expect(byKey('payment-open-dispute'), findsOneWidget);
    expect(byKey('purchase-leave-approval-required'), findsNothing);
  });

  testWidgets(
    'organiser handles stale claims and keeps all three pickup confirmation modes',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend(status: 'claimed')
        ..failDecisionAsStale = true;
      final server = serverFor(backend, organizerId);
      final container = await open(
        tester,
        server,
        '$paymentPath?share=$shareId',
      );
      expect(byKey('purchase-mark-paid'), findsNothing);
      expect(byKey('purchase-open-qr'), findsNothing);
      await tap(tester, byKey('purchase-reject-$shareId'));
      expect(find.textContaining('Payment status changed'), findsOneWidget);
      await tap(tester, byKey('purchase-reject-$shareId'));
      expect(find.text('Payment rejected'), findsOneWidget);
      final decisions = server.sent
          .where((r) => r.path.endsWith('/payment/decision'))
          .toList();
      expect(decisions.map((r) => r.json['version']), [1, 2]);
      expect(
        decisions.first.headers['Idempotency-Key'],
        isNot(decisions.last.headers['Idempotency-Key']),
      );
      backend.status = 'claimed';
      backend.claimVersion++;
      await tap(tester, find.byTooltip('Refresh payment status'));
      await tap(tester, byKey('purchase-confirm-$shareId'));
      expect(find.text('Payment confirmed'), findsOneWidget);
      await tap(tester, byKey('purchase-open-qr'));
      expect(byKey('qr-show-$shareId'), findsOneWidget);
      expect(byKey('qr-scan-$shareId'), findsOneWidget);
      expect(find.textContaining('Whoever has a connection'), findsOneWidget);

      await tap(tester, find.text('Enter code'));
      expect(find.byType(ConfirmationCodeScreen), findsOneWidget);
      expect(
        find.byKey(const Key('qr-confirmation-$shareId'), skipOffstage: false),
        findsNothing,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(byKey('purchase-open-qr'), findsOneWidget);

      container.read(networkStatusProvider.notifier).unreachable();
      await tester.pumpAndSettle();
      await tap(tester, byKey('purchase-open-qr'));
      expect(byKey('qr-show-$shareId'), findsOneWidget);
      expect(byKey('qr-scan-$shareId'), findsOneWidget);
      expect(find.text('Enter code'), findsOneWidget);
      await tap(tester, find.text('Use offline QR'));
      expect(find.byType(OfflineQrScreen), findsOneWidget);
      expect(
        find.byKey(const Key('qr-confirmation-$shareId'), skipOffstage: false),
        findsNothing,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(byKey('purchase-open-qr'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'paid cancellation requires explicit refund confirmation in the request',
    (tester) async {
      wide(tester);
      english(tester);
      final backend = PaymentBackend(status: 'confirmed');
      final server = serverFor(backend, organizerId);
      await openPurchase(tester, server);
      await tap(tester, byKey('listing-cancel'));
      final confirm = byKey('listing-cancel-confirm');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(
        byKey('listing-cancel-reason'),
        'Supplier cancelled',
      );
      await tap(tester, byKey('purchase-refunds-confirmed'));
      await tap(tester, confirm);
      final request = server.sent.singleWhere(
        (r) => r.path.endsWith('/cancel'),
      );
      expect(request.json, {
        'reason': 'Supplier cancelled',
        'refunds_confirmed': true,
      });
    },
  );

  group('mobile references', () {
    setUpAll(() async {
      final text = FontLoader('Manrope');
      for (final weight in [400, 500, 600, 700]) {
        text.addFont(
          rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
        );
      }
      await text.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });

    for (final (name, mark, owner, issued) in [
      ('participant-unmarked', null, false, false),
      ('participant-claimed', 'claimed', false, false),
      ('participant-confirmed', 'confirmed', false, false),
      ('participant-issued', 'confirmed', false, true),
      ('organiser-claimed', 'claimed', true, false),
      ('organiser-confirmed', 'confirmed', true, false),
    ]) {
      testWidgets(name, (tester) async {
        mobile(tester);
        final backend = PaymentBackend(status: mark)
          ..longName = true
          ..issued = issued;
        final server = serverFor(backend, owner ? organizerId : participantId);
        await open(
          tester,
          server,
          owner ? '$paymentPath?share=$shareId' : paymentPath,
        );
        expect(byKey('purchase-payment-status'), findsOneWidget);
        await expectLater(
          find.byType(Scaffold).last,
          matchesGoldenFile('goldens/purchase-$name.png'),
        );
      });
    }
  });
}

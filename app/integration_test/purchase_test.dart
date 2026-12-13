// Real API acceptance. Run via backend/tests/test_purchase_client.py, which
// provisions two independent accounts and a disposable PostgreSQL/Redis
// stand.
import 'dart:async';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/api_config.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/listings/presentation/purchase_payment.dart'
    show PurchasePickup;
import 'package:campus/src/features/listings/presentation/purchase_setup.dart';
import 'package:campus/src/features/qr/presentation/meeting_qr_code.dart';
import 'package:campus/src/features/qr/presentation/qr_camera.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'listing_editor_steps.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  testWidgets('two users collect, pay and pick up purchase shares', (
    tester,
  ) async {
    var ownerRefresh = const String.fromEnvironment(
      'CAMPUS_TEST_OWNER_REFRESH',
    );
    var participantRefresh = const String.fromEnvironment(
      'CAMPUS_TEST_PARTICIPANT_REFRESH',
    );
    const fixedListing = String.fromEnvironment('CAMPUS_TEST_PURCHASE_LISTING');
    const share = String.fromEnvironment('CAMPUS_TEST_PURCHASE_SHARE');
    final api = ApiConfig.fromEnvironment().baseUrl;
    expect(api.scheme, 'http');
    expect(api.host, '127.0.0.1');
    expect(api.hasPort, isTrue);
    expect(ownerRefresh, isNotEmpty);
    expect(participantRefresh, isNotEmpty);
    expect(fixedListing, isNotEmpty);
    expect(share, isNotEmpty);
    String? scannedCode;
    ProviderContainer? container;
    AppDatabase? database;

    Future<void> until(Finder finder) async {
      for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsWidgets);
    }

    Future<void> scrollTo(Finder finder) async {
      await tester.dragUntilVisible(
        finder,
        find.byType(Scrollable).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
    }

    Future<void> start(String refresh) async {
      await tester.pumpWidget(const SizedBox());
      container?.dispose();
      container = null;
      await database?.close();
      final localDatabase = database = AppDatabase(NativeDatabase.memory());
      FlutterSecureStorage.setMockInitialValues({
        AuthStorage.deviceIdKey: const String.fromEnvironment(
          'CAMPUS_TEST_DEVICE',
        ),
        AuthStorage.refreshTokenKey: refresh,
      });
      final package = await PackageInfo.fromPlatform();
      final next = ProviderContainer(
        overrides: [
          clientInfoProvider.overrideWithValue(ClientInfo.current(package)),
          appDatabaseProvider.overrideWithValue(localDatabase),
          qrCameraBuilderProvider.overrideWithValue(
            (context, onDetect) => TextButton(
              key: const Key('fixture-scan-presented-qr'),
              onPressed: () => onDetect(scannedCode!),
              child: const Text('Scan fixture code'),
            ),
          ),
        ],
      );
      container = next;
      await next.read(settingsControllerProvider.future);
      await next
          .read(settingsControllerProvider.notifier)
          .setLanguage(AppLanguage.english);
      await next.read(authStatusProvider.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: next, child: const CampusApp()),
      );
      await until(find.byKey(const Key('shell-create')));
      await tester.pumpAndSettle();
    }

    Finder key(String name) => find.byKey(Key(name));
    Future<void> tap(Finder finder) async {
      await until(finder);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> openFixed() async {
      unawaited(
        container!.read(appRouterProvider).push('/listings/$fixedListing'),
      );
      await until(find.text('Integration pickup'));
      await until(key('purchase-summary'));
      await tester.pumpAndSettle();
    }

    Future<String> refreshToken() async =>
        (await storage.read(key: AuthStorage.refreshTokenKey))!;

    try {
      await start(ownerRefresh);
      await tester.tap(find.byKey(const Key('shell-create')));
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('create-/purchase/new'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final category = find.byKey(const Key('purchase-category'));
      await until(category);
      await chooseListingCategory(tester, category);
      await tester.enterText(
        find.byKey(const Key('purchase-title')),
        'Integration rice',
      );
      await tester.enterText(
        find.byKey(const Key('purchase-description')),
        'Bulk order from the market',
      );
      final unit = find.byKey(const Key('purchase-unit'));
      await scrollTo(unit);
      await tester.enterText(unit, 'kg');
      await scrollTo(find.byKey(const Key('purchase-price')));
      await tester.enterText(find.byKey(const Key('purchase-price')), '12.50');
      await scrollTo(find.byKey(const Key('purchase-min-units')));
      await tester.enterText(find.byKey(const Key('purchase-min-units')), '2');
      await scrollTo(find.byKey(const Key('purchase-max-units')));
      await tester.enterText(find.byKey(const Key('purchase-max-units')), '10');
      await submitListing(tester, find.byKey(const Key('purchase-submit')));
      await until(find.byKey(const Key('shell-create')));
      await until(find.text('Integration rice'));
      ownerRefresh = (await storage.read(key: AuthStorage.refreshTokenKey))!;

      await start(participantRefresh);
      await until(find.text('Integration rice'));
      await tester.tap(find.text('Integration rice'));
      await tester.pumpAndSettle();
      await until(find.byKey(const Key('purchase-summary')));
      await scrollTo(find.byKey(const Key('purchase-share-units')));
      await tester.enterText(
        find.byKey(const Key('purchase-share-units')),
        '2',
      );
      await submitListing(tester, key('purchase-share-join'));
      await until(key('purchase-share-amount'));
      expect(find.text('Share: 2 units'), findsOneWidget);
      expect(find.text('Amount: ₽25.00'), findsOneWidget);

      // The join and change forms reuse the quantity key. Wait for the
      // live change form rather than editing a stale join field during refresh.
      final changeShare = find.byWidgetPredicate(
        (widget) =>
            widget is FilledButton &&
            widget.key == const Key('purchase-share-change') &&
            widget.onPressed != null,
        description: 'enabled Change Share after the saved two-unit share',
      );
      await until(changeShare);
      final changeForm = find.ancestor(
        of: changeShare,
        matching: find.byType(Form),
      );
      final changeUnits = find.descendant(
        of: changeForm,
        matching: key('purchase-share-units'),
      );
      await scrollTo(changeUnits);
      await tester.enterText(changeUnits, '3');
      final newAmount = find.descendant(
        of: changeForm,
        matching: find.text('New amount: ₽37.50'),
      );
      await until(newAmount);
      await dismissListingKeyboard(tester);
      for (
        var i = 0;
        i < 200 && changeShare.hitTestable().evaluate().isEmpty;
        i++
      ) {
        if (changeShare.evaluate().length == 1) {
          await Scrollable.ensureVisible(
            tester.element(changeShare),
            alignment: 0.5,
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(changeShare.hitTestable(), findsOneWidget);
      expect(tester.widget<TextFormField>(changeUnits).controller?.text, '3');
      expect(newAmount, findsOneWidget);
      await tester.tap(changeShare.hitTestable());
      await until(find.text('Share: 3 units'));
      expect(find.text('Amount: ₽37.50'), findsOneWidget);
      expect(find.text('New amount: ₽37.50'), findsOneWidget);
      participantRefresh = await refreshToken();

      await start(ownerRefresh);
      await until(find.text('Integration rice'));
      await tester.tap(find.text('Integration rice'));
      await tester.pumpAndSettle();
      await until(find.byKey(const Key('purchase-summary')));
      await scrollTo(find.byKey(const Key('purchase-composition-total')));
      expect(find.text('Total: 3 units, ₽37.50'), findsOneWidget);
      await openFixed();
      await scrollTo(key('purchase-edit-price'));
      final beforePriceVersion = tester
          .widget<PurchasePaymentSetup>(find.byType(PurchasePaymentSetup))
          .listing
          .version;
      await tap(key('purchase-edit-price'));
      await tester.enterText(key('purchase-actual-price'), '15.00');
      await tester.enterText(
        key('purchase-price-reason'),
        'Supplier price changed',
      );
      await submitListing(tester, key('purchase-save-setup'));
      // A closed price form alone does not mean the new version is loaded.
      await until(
        find.byWidgetPredicate(
          (widget) =>
              widget is PurchasePaymentSetup &&
              widget.fresh &&
              widget.listing.version > beforePriceVersion &&
              num.tryParse(widget.composition.unitPrice) == 15,
          description:
              'fresh listing and composition after actual price change',
        ),
      );
      final pickupSetup = find.byWidgetPredicate(
        (widget) =>
            widget is FilledButton &&
            widget.key == const Key('purchase-setup-pickup') &&
            widget.onPressed != null,
        description: 'enabled pickup setup for the refreshed listing',
      );
      await until(pickupSetup);
      await scrollTo(pickupSetup);
      await Scrollable.ensureVisible(
        tester.element(pickupSetup),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      expect(pickupSetup.hitTestable(), findsOneWidget);
      await tester.tap(pickupSetup.hitTestable());
      await tester.pumpAndSettle();
      await until(key('purchase-pickup-location'));
      await tester.ensureVisible(key('purchase-pickup-location'));
      await tester.enterText(
        key('purchase-pickup-location'),
        'Campus reception',
      );
      await until(
        find.byWidgetPredicate(
          (widget) =>
              widget is FilledButton &&
              widget.key == const Key('purchase-save-setup') &&
              widget.onPressed != null,
        ),
      );
      await submitListing(tester, key('purchase-save-setup'));
      await until(
        find.byWidgetPredicate(
          (widget) =>
              widget is PurchasePickup && widget.place == 'Campus reception',
          description: 'saved Campus reception pickup outside the editor',
        ),
      );
      ownerRefresh = await refreshToken();

      await start(participantRefresh);
      await openFixed();
      await scrollTo(key('purchase-payment-open'));
      await tap(key('purchase-payment-open'));
      await tap(key('purchase-mark-paid'));
      await until(find.text('The organiser is checking your payment'));
      participantRefresh = await refreshToken();

      await start(ownerRefresh);
      await openFixed();
      await scrollTo(key('purchase-payment-open-$share'));
      await tap(key('purchase-payment-open-$share'));
      await tap(key('purchase-confirm-$share'));
      await tap(key('purchase-open-qr'));
      await tap(key('qr-show-$share'));
      final code = key('qr-presenter-code');
      await until(code);
      scannedCode = tester.widget<MeetingQrCode>(code).document.encode();

      await start(participantRefresh);
      await openFixed();
      await scrollTo(key('purchase-payment-open'));
      await tap(key('purchase-payment-open'));
      await tap(key('purchase-open-qr'));
      await tap(key('qr-scan-$share'));
      await tap(key('fixture-scan-presented-qr'));
      await until(key('qr-scanner-success'));
    } finally {
      await tester.pumpWidget(const SizedBox());
      container?.dispose();
      await database?.close();
      FlutterSecureStorage.setMockInitialValues({});
    }
  });
}

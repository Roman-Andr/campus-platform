// Real API acceptance. Run via backend/tests/test_help_client.py, which
// provisions three independent accounts and a disposable PostgreSQL stand.
import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/features/listings/presentation/components/service_listing_layout.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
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
  testWidgets('three users apply, select, refuse and select again', (
    tester,
  ) async {
    const ownerRefresh0 = String.fromEnvironment('CAMPUS_TEST_OWNER_REFRESH');
    const firstRefresh0 = String.fromEnvironment('CAMPUS_TEST_FIRST_REFRESH');
    const secondRefresh0 = String.fromEnvironment('CAMPUS_TEST_SECOND_REFRESH');
    expect(ownerRefresh0, isNotEmpty);
    expect(firstRefresh0, isNotEmpty);
    expect(secondRefresh0, isNotEmpty);
    ProviderContainer? container;

    Future<void> until(Finder finder) async {
      for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsWidgets);
    }

    Future<String> savedToken() async =>
        (await storage.read(key: AuthStorage.refreshTokenKey))!;

    Future<String> start(String refresh) async {
      await tester.pumpWidget(const SizedBox());
      container?.dispose();
      await storage.deleteAll();
      await storage.write(
        key: AuthStorage.deviceIdKey,
        value: const String.fromEnvironment('CAMPUS_TEST_DEVICE'),
      );
      await storage.write(key: AuthStorage.refreshTokenKey, value: refresh);
      final package = await PackageInfo.fromPlatform();
      final next = ProviderContainer(
        overrides: [
          clientInfoProvider.overrideWithValue(ClientInfo.current(package)),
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
      return savedToken();
    }

    Future<void> openRequest() async {
      await until(find.text('Integration help'));
      await tester.tap(find.text('Integration help'));
      await tester.pumpAndSettle();
    }

    Future<void> tapVisible(Finder target) async {
      await until(target);
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pump();
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
    }

    Future<void> respond() async {
      await tapVisible(find.text('Respond'));
      await until(find.text('Your response is waiting for the author.'));
    }

    Future<void> select(String name) async {
      await until(find.text(name));
      final card = find.ancestor(
        of: find.text(name),
        matching: find.byType(ListingDetailCard),
      );
      final button = find.descendant(
        of: card,
        matching: find.text('Choose executor'),
      );
      await tapVisible(button);
      await until(find.descendant(of: card, matching: find.text('Executor')));
    }

    try {
      var ownerRefresh = await start(ownerRefresh0);
      await tester.tap(find.byKey(const Key('shell-create')));
      await tester.pumpAndSettle();
      final action = find.byKey(const Key('create-/help/new'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final category = find.byKey(const Key('help-category'));
      await until(category);
      await chooseListingCategory(tester, category);
      await tester.enterText(
        find.byKey(const Key('help-title')),
        'Integration help',
      );
      await tester.enterText(
        find.byKey(const Key('help-description')),
        'Two floors, no elevator.',
      );
      await dismissListingKeyboard(tester);
      final publish = find.descendant(
        of: find.byKey(const Key('help-publish')),
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(publish).onPressed, isNotNull);
      final viewport = Scrollable.of(tester.element(publish)).position;
      viewport.jumpTo(viewport.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        publish.hitTestable(),
        findsOneWidget,
        reason:
            'Publish is at ${tester.getRect(publish)} after scrolling to '
            '${viewport.pixels} of ${viewport.maxScrollExtent}; '
            'viewport height ${viewport.viewportDimension}',
      );
      await tester.tap(publish);
      await until(find.byKey(const Key('shell-create')));
      await until(find.text('Integration help'));
      ownerRefresh = await savedToken();

      var firstRefresh = await start(firstRefresh0);
      await openRequest();
      await respond();
      firstRefresh = await savedToken();

      var secondRefresh = await start(secondRefresh0);
      await openRequest();
      await respond();
      secondRefresh = await savedToken();

      ownerRefresh = await start(ownerRefresh);
      await openRequest();
      await select('Dana Doe');
      ownerRefresh = await savedToken();

      firstRefresh = await start(firstRefresh);
      await openRequest();
      await tapVisible(find.text('Cancel request or reservation'));
      final confirm = find.byKey(const Key('interaction-cancel-confirm'));
      await until(confirm.hitTestable());
      await tester.tap(confirm);
      await until(find.text('Cancelled'));
      firstRefresh = await savedToken();

      ownerRefresh = await start(ownerRefresh);
      await openRequest();
      await select('Egor Petrov');
      ownerRefresh = await savedToken();

      secondRefresh = await start(secondRefresh);
      await openRequest();
      await until(find.text('You are the executor.'));
      expect(find.text('You are the executor.'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      container?.dispose();
      await storage.deleteAll();
    }
  });
}

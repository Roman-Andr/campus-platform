import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

void main() {
  for (final (language, title, move) in [
    (AppLanguage.english, 'Keyboard shortcuts', 'Move focus forward or back'),
    (
      AppLanguage.russian,
      'Горячие клавиши',
      'Перевести фокус вперёд или назад',
    ),
  ]) {
    testWidgets('keyboard help is reachable in ${language.name} at 200%', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(AppSettings(language: language)),
      );
      final router = container.read(appRouterProvider)..go(AppRoutes.settings);
      await tester.pumpAndSettle();
      final help = find.text(title);
      await tester.scrollUntilVisible(help, 250);
      await tester.tap(help);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, AppRoutes.keyboardHelp);
      expect(find.text(move), findsOneWidget);
      final send = find.text('Ctrl+Enter');
      await tester.scrollUntilVisible(send, 200);
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      router.pop();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, AppRoutes.settings);
    });
  }

  testWidgets('the settings route still redirects guests to sign-in', (
    tester,
  ) async {
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.english),
      ),
      secure: const {},
    );
    final router = container.read(appRouterProvider)..go(AppRoutes.settings);
    await tester.pumpAndSettle();

    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      AppRoutes.signIn,
    );
    expect(find.byKey(const Key('devices')), findsNothing);
    expect(find.byKey(const Key('consents')), findsNothing);
    expect(find.byKey(const Key('sign-out')), findsNothing);
  });

  testWidgets('appearance and language update independently through the hub', (
    tester,
  ) async {
    final repository = InMemorySettingsRepository(
      const AppSettings(language: AppLanguage.english),
    );
    final container = await tester.pumpCampusApp(
      repository,
      adapter: FakeHttpAdapter()..reply(200, tokensJson(1)),
    );
    final router = container.read(appRouterProvider)..go(AppRoutes.settings);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(PaletteId.sage)));
    await tester.pumpAndSettle();
    expect(
      repository.saved,
      const AppSettings(
        paletteId: PaletteId.sage,
        language: AppLanguage.english,
      ),
    );
    final dark = find.byKey(const ValueKey(ThemeMode.dark));
    await tester.ensureVisible(dark);
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(dark)).brightness, Brightness.dark);
    router.pop();
    await tester.pumpAndSettle();

    expect(find.text('Sage · Dark'), findsOneWidget);
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(AppLanguage.russian)));
    await tester.pumpAndSettle();
    expect(find.text('Язык'), findsOneWidget);
    expect(
      repository.saved,
      const AppSettings(
        paletteId: PaletteId.sage,
        themeMode: ThemeMode.dark,
        language: AppLanguage.russian,
      ),
    );
  });
}

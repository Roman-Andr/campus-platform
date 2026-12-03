import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/account_emails/application/account_emails.dart';
import 'package:campus/src/features/account_emails/presentation/account_emails_screen.dart';
import 'package:campus/src/features/consents/application/consents.dart';
import 'package:campus/src/features/consents/presentation/consents_screen.dart';
import 'package:campus/src/features/privacy/application/privacy.dart';
import 'package:campus/src/features/privacy/domain/privacy.dart';
import 'package:campus/src/features/privacy/presentation/blocked_users_screen.dart';
import 'package:campus/src/features/privacy/presentation/message_policy_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/sessions/application/device_sessions.dart';
import 'package:campus/src/features/sessions/presentation/devices_screen.dart';
import 'package:campus/src/features/settings/data/settings_repository.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:campus/src/features/settings/presentation/settings_preference_screen.dart';
import 'package:campus/src/features/settings/presentation/settings_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../privacy/privacy_fixtures.dart' as fixtures;

void main() {
  setUpAll(() async {
    final loader = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      loader.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await loader.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  const appearance = SettingsPreferenceScreen(
    preference: SettingsPreference.appearance,
  );
  const screens = <String, Widget>{
    'hub': SettingsScreen(),
    'hub_large_text_dark': SettingsScreen(),
    'appearance': appearance,
    'appearance_large_text': appearance,
    'emails': AccountEmailsScreen(),
    'devices': DevicesScreen(),
    'message_policy': MessagePolicyScreen(),
    'blocked_users': BlockedUsersScreen(),
    'documents': ConsentsScreen(),
  };
  final time = DateTime(2026, 11, 14, 10);
  for (final entry in screens.entries) {
    testWidgets('${entry.key} uses the settings design', (tester) async {
      final (palette, brightness, language, scale) = switch (entry.key) {
        'hub_large_text_dark' => (
          PaletteId.lavender,
          Brightness.dark,
          'ru',
          2.0,
        ),
        'appearance' => (PaletteId.sky, Brightness.dark, 'en', 1.0),
        'appearance_large_text' => (
          PaletteId.sage,
          Brightness.light,
          'ru',
          2.0,
        ),
        'emails' => (PaletteId.peach, Brightness.dark, 'en', 2.0),
        'blocked_users' => (PaletteId.sage, Brightness.dark, 'ru', 2.0),
        'documents' => (PaletteId.lavender, Brightness.light, 'en', 2.0),
        'devices' => (PaletteId.lavender, Brightness.dark, 'ru', 1.0),
        _ => (PaletteId.lavender, Brightness.light, 'ru', 1.0),
      };
      await tester.binding.setSurfaceSize(Size(scale == 2 ? 340 : 390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(
        overrides: [
          authStatusProvider.overrideWithBuild(
            (_, _) => AuthenticationStatus.authenticated,
          ),
          settingsRepositoryProvider.overrideWithValue(
            InMemorySettingsRepository(
              AppSettings(
                paletteId: palette,
                themeMode: brightness == Brightness.dark
                    ? ThemeMode.dark
                    : ThemeMode.system,
              ),
            ),
          ),
          accountEmailsProvider.overrideWith(
            (_) => [
              AddressOutput(
                id: 'example-address',
                email: 'firstname.long-surname@department.university.example',
                kind: AddressOutputKind.corporate,
                verifiedAt: time,
              ),
            ],
          ),
          deviceSessionsProvider.overrideWith(
            (_) => [
              SessionOutput(
                id: 'example-other',
                deviceName: null,
                platform: 'web',
                signedInAt: time,
                lastActiveAt: time,
                current: false,
              ),
              SessionOutput(
                id: 'example-current',
                deviceName: 'Телефон',
                platform: 'android',
                signedInAt: time,
                lastActiveAt: time,
                current: true,
              ),
            ],
          ),
          myProfileProvider.overrideWithBuild((_, _) => null),
          messagePolicyControllerProvider.overrideWithBuild(
            (_, _) => MessagePolicy.related,
          ),
          blockedUsersProvider.overrideWithBuild(
            (_, _) => BlockedUsersState(
              items: [
                fixtures.blockedUser(
                  firstName: 'Александра',
                  lastName: 'Константинова-Воскресенская',
                  blockedAt: time,
                ),
              ],
            ),
          ),
          documentsProvider.overrideWith(
            (_) => consentDocumentsJson.map(DocumentOutput.fromJson).toList(),
          ),
          consentStatusProvider.overrideWith((_) => true),
          consentHistoryProvider.overrideWithBuild(
            (_, _) => (
              page: const PageConsentHistoryEntry(items: [], nextPage: null),
              busy: false,
              pageError: null,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      const golden = Key('settings-golden');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: CampusTheme.build(palette, brightness),
            locale: Locale(language),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: RepaintBoundary(key: golden, child: child),
            ),
            home: entry.value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(golden),
        matchesGoldenFile('goldens/${entry.key}.png'),
      );
      if (entry.key == 'hub_large_text_dark') {
        final signOut = find.byKey(const Key('sign-out'));
        await tester.ensureVisible(signOut);
        await tester.pumpAndSettle();
        expect(signOut.hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/api/client_update.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/auth/application/sign_in_flow.dart';
import 'package:campus/src/features/auth/presentation/sign_in_code_screen.dart';
import 'package:campus/src/features/auth/presentation/sign_in_email_screen.dart';
import 'package:campus/src/features/auth/presentation/sign_in_name_screen.dart';
import 'package:campus/src/features/consents/application/consents.dart';
import 'package:campus/src/features/consents/presentation/consents_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/profile/application/profile_photo.dart';
import 'package:campus/src/features/profile/application/skills.dart';
import 'package:campus/src/features/profile/presentation/profile_form_screen.dart';
import 'package:campus/src/features/profile/presentation/profile_steps.dart';
import 'package:campus/src/features/update/presentation/update_required_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      loader.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  const screens = <String, Widget>{
    'email': SignInEmailScreen(),
    'email_dark': SignInEmailScreen(),
    'code': SignInCodeScreen(),
    'name': SignInNameScreen(),
    'campus': ProfileFormScreen(onboarding: true),
    'photo': ProfilePhotoStepScreen(),
    'skills': ProfileSkillsStepScreen(),
    'consents': ConsentsScreen(requiredAcceptance: true),
    'update': UpdateRequiredScreen(),
  };

  for (final entry in screens.entries) {
    testWidgets('${entry.key} uses the Soft Grid theme', (tester) async {
      final name = entry.key;
      final (palette, brightness, language, scale) = switch (name) {
        'email_dark' => (PaletteId.lavender, Brightness.dark, 'ru', 1.0),
        'code' || 'photo' => (PaletteId.sky, Brightness.dark, 'en', 1.0),
        'skills' => (PaletteId.sage, Brightness.light, 'en', 1.0),
        'update' => (PaletteId.peach, Brightness.dark, 'en', 2.0),
        _ => (PaletteId.lavender, Brightness.light, 'ru', 1.0),
      };
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(
        overrides: [
          clientInfoProvider.overrideWithValue(testClientInfo),
          myProfileProvider.overrideWithBuild(
            (_, _) => UserOutput.fromJson({...userJson, ...filledProfileJson}),
          ),
          citiesProvider.overrideWith(
            (_) => const [
              CityOut(
                id: 'city-moscow',
                name: 'Москва',
                code: 'moscow',
                timezone: 'Europe/Moscow',
              ),
            ],
          ),
          dormitoriesProvider('city-moscow').overrideWith(
            (_) => const [
              CityPlaceOut(
                id: 'dorm-dubki',
                name: 'Дубки',
                code: 'dubki',
                cityId: 'city-moscow',
                cityTimezone: 'Europe/Moscow',
              ),
            ],
          ),
          facultiesProvider('city-moscow').overrideWith(
            (_) => const [
              CityPlaceOut(
                id: 'faculty-economics',
                name: 'Экономика',
                code: 'economics',
                cityId: 'city-moscow',
                cityTimezone: 'Europe/Moscow',
              ),
            ],
          ),
          myPhotoProvider.overrideWithBuild((_, _) => null),
          mySkillsProvider.overrideWithBuild(
            (_, _) => const SkillsOutput(
              can: [
                SkillTagOutput(id: 'photo', code: 'photo', name: 'Photography'),
              ],
              wants: [],
            ),
          ),
          documentsProvider.overrideWith(
            (_) => consentDocumentsJson.map(DocumentOutput.fromJson).toList(),
          ),
        ],
      );
      addTearDown(container.dispose);
      if (name == 'code') {
        container
            .read(signInFlowProvider.notifier)
            .codeSent('student@uni.test');
      }
      if (name == 'update') {
        container.read(clientUpdateRequiredProvider.notifier).require('1.2.0');
      }

      const golden = Key('access-golden');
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
        matchesGoldenFile('goldens/$name.png'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

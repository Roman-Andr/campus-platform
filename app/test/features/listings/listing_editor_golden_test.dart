import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/widgets/city_date_time_picker.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/presentation/help_screen.dart';
import 'package:campus/src/features/listings/presentation/skill_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:clock/clock.dart';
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
import 'skills_widget_test.dart' show tapVisible;

const _golden = Key('listing-editor-golden');

Future<void> pumpEditor(
  WidgetTester tester, {
  required Widget screen,
  required Locale locale,
  required ThemeData theme,
  required double textScale,
  required String category,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        itemDraftSessionProvider.overrideWith((ref, route) => ('golden', null)),
        itemDraftStoreProvider.overrideWithValue(InMemoryItemDraftStore()),
        networkAvailabilityProvider.overrideWith((_) => const Stream.empty()),
        myProfileProvider.overrideWithBuild(
          (_, _) => UserOutput.fromJson({
            ...userJson,
            ...filledProfileJson,
            // The city offset differs from both the CI runner and Minsk.
            'city_timezone': 'Europe/Paris',
          }),
        ),
        listingCategoriesProvider.overrideWith(
          (_) => [
            CategoryOutput(id: 'category', name: category, code: 'category'),
          ],
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: RepaintBoundary(key: _golden, child: child),
        ),
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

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

  testWidgets('skill editor shows required fields in the light theme', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      screen: const CreateSkillScreen(),
      locale: const Locale('ru'),
      theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
      textScale: 1,
      category: 'Учёба',
    );
    await tapVisible(tester, find.byKey(const Key('skill-publish')));
    expect(find.text('Заполните это поле.'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(_golden),
      matchesGoldenFile('goldens/skill_required_fields.png'),
    );
  });

  testWidgets('help deadline stays reachable at 200% text with the keyboard', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 2, 12);
    await withClock(Clock(() => now), () async {
      await pumpEditor(
        tester,
        screen: const CreateHelpScreen(),
        locale: const Locale('en'),
        theme: CampusTheme.build(PaletteId.peach, Brightness.dark),
        textScale: 2,
        category: 'Everyday help',
      );
      await tester.enterText(
        find.byKey(const Key('help-title')),
        'Help carry books',
      );
      await tester.enterText(
        find.byKey(const Key('help-description')),
        'Two boxes to the library.',
      );
      await tapVisible(tester, find.byKey(const Key('help-category')));
      await tester.tap(find.text('Everyday help').last);
      await tester.pumpAndSettle();

      await tester.showKeyboard(find.byKey(const Key('help-title')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      now = now.add(const Duration(days: 2));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const Key('help-publish')));
      final error = find.byKey(const Key('help-deadline-error'));
      expect(error, findsOneWidget);
      expect(find.text('Choose a future deadline.'), findsOneWidget);

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.ensureVisible(error);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(_golden),
        matchesGoldenFile('goldens/help_expired_deadline_large_text.png'),
      );

      // An expired selection is still shown in the form. Reopening the
      // calendar starts on a date within the selectable range.
      final picker = find.byKey(const Key('help-deadline'));
      expect(
        tester.widget<CityDateTimePicker>(picker).value.isBefore(now),
        isTrue,
      );
      await tapVisible(tester, find.text('Choose date and time'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });
  });
}

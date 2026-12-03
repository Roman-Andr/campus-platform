import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/presentation/create_listing_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import 'photo_fixtures.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      font.addFont(rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'));
    }
    await font.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  const frame = Key('item-editor-golden');

  Future<void> mount(
    WidgetTester tester, {
    required bool dark,
    required String kind,
  }) async {
    await tester.binding.setSurfaceSize(Size(dark ? 360 : 390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          myProfileProvider.overrideWithBuild(
            (_, _) => UserOutput.fromJson({...userJson, ...filledProfileJson}),
          ),
          listingCategoriesProvider.overrideWith(
            (_) async => const [
              CategoryOutput(id: 'books', code: 'books', name: 'Книги'),
            ],
          ),
          photoConfigProvider.overrideWithValue(testPhotoConfig),
          photoPickerProvider.overrideWithValue(
            FakePhotoPicker(hasCamera: false),
          ),
        ],
        child: MaterialApp(
          theme: CampusTheme.build(
            dark ? PaletteId.sky : PaletteId.lavender,
            dark ? Brightness.dark : Brightness.light,
          ),
          locale: Locale(dark ? 'en' : 'ru'),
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
              textScaler: TextScaler.linear(dark ? 2.0 : 1.0),
              disableAnimations: true,
            ),
            child: RepaintBoundary(key: frame, child: child),
          ),
          home: CreateListingScreen(kind: kind),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Russian exchange editor in lavender light', (tester) async {
    await mount(tester, dark: false, kind: 'exchange');
    await tester.enterText(
      find.byKey(const Key('listing-title')),
      'Атлас по ботанике',
    );
    await tester.enterText(
      find.byKey(const Key('listing-description')),
      'Атлас в хорошем состоянии.',
    );
    await tester.enterText(
      find.byKey(const Key('listing-exchange-terms')),
      'Книгу по истории архитектуры.',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(frame),
      matchesGoldenFile('goldens/item_exchange_ru.png'),
    );
  });

  testWidgets('loan editor keeps long text at 2x with keyboard and Back', (
    tester,
  ) async {
    await mount(tester, dark: true, kind: 'loan');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    final description = find.byKey(const Key('listing-description'));
    final text = List.filled(
      18,
      'Pick up the lamp near the lecture hall.',
    ).join(' ');
    await tester.ensureVisible(description);
    await tester.enterText(description, text);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(frame),
      matchesGoldenFile('goldens/item_loan_unsaved_en.png'),
    );

    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(description).controller!.text, text);
    final period = find.byKey(const Key('loan-days'));
    await tester.ensureVisible(period);
    expect(period.hitTestable(), findsOneWidget);
  });
}

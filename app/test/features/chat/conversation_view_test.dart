import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../catalog/conversation_stories.dart';

const conversation = Key('conversation');
const input = Key('chat-input');
const send = Key('chat-send');

Widget host({
  bool group = false,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  double scale = 1,
}) => MaterialApp(
  theme: CampusTheme.build(PaletteId.lavender, brightness),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: locale,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: RepaintBoundary(
    key: conversation,
    child: ConversationStory(group: group),
  ),
);

void main() {
  setUpAll(() async {
    final fonts = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      fonts.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await fonts.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final brightness in Brightness.values) {
    testWidgets('conversation golden in ${brightness.name} mode', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 760);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        host(
          brightness: brightness,
          group: brightness == Brightness.dark,
          locale: const Locale('ru'),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(conversation),
        matchesGoldenFile('goldens/conversation_${brightness.name}.png'),
      );
    });
  }

  testWidgets('message states are exposed as localized semantics', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();

    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    try {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      for (final label in [
        'Read by you',
        'edited',
        'Waiting to be sent',
        'Not sent',
        'Message deleted',
      ]) {
        expect(
          find.bySemanticsLabel(RegExp(label, caseSensitive: false)),
          findsAtLeastNWidgets(1),
        );
      }
    } finally {
      handle.dispose();
    }
  });

  testWidgets(
    'large text, attachments and keyboard leave the composer usable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 680);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        host(group: true, scale: 2, locale: const Locale('ru')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(input));
      tester.view.viewInsets = const FakeViewPadding(bottom: 275);
      final draft = List.filled(
        12,
        'Длинное сообщение для участников группы',
      ).join('\n');
      await tester.enterText(find.byKey(input), draft);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.byKey(input)).controller?.text,
        draft,
      );
      expect(find.byKey(send).hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(find.byKey(send)).dy, lessThanOrEqualTo(405));
      expect(tester.takeException(), isNull);
    },
  );
}

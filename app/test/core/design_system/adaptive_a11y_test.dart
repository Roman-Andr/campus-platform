import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/patterns/form.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/home/presentation/discovery_tiles.dart';
import 'package:campus/src/features/listings/domain/feed.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child, {required Locale locale, required double scale}) =>
    MaterialApp(
      theme: CampusTheme.build(PaletteId.sage, Brightness.dark),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: child,
    );

Iterable<SemanticsNode> _traverse(SemanticsNode node) sync* {
  yield node;
  for (final child in node.debugListChildrenInOrder(
    DebugSemanticsDumpOrder.traversalOrder,
  )) {
    yield* _traverse(child);
  }
}

void main() {
  for (final (size, scale, language) in [
    (const Size(320, 844), 2.0, 'ru'),
    (const Size(600, 640), 1.0, 'en'),
    (const Size(1100, 640), 1.0, 'ru'),
  ]) {
    testWidgets('discovery follows the same reading and Tab order at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      final actions = <Object>[];
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: DiscoveryTiles(
                onThings: () => actions.add('things'),
                onKind: actions.add,
              ),
            ),
          ),
          locale: Locale(language),
          scale: scale,
        ),
      );
      final l = tester.element(find.byType(DiscoveryTiles)).l10n;
      final labels = [
        l.discoveryThings,
        l.discoveryHelp,
        l.discoverySkills,
        l.discoveryEvents,
        l.discoveryPurchases,
      ];
      final nodes = _traverse(
        tester.binding.rootPipelineOwner.semanticsOwner!.rootSemanticsNode!,
      ).where((node) => node.flagsCollection.isButton);
      expect([
        for (final node in nodes)
          for (final label in labels)
            if (node.label.split('\n').contains(label)) label,
      ], labels);
      for (var i = 0; i < labels.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        if (i == 0) {
          final tile = find.byKey(const Key('discovery-things'));
          final theme = Theme.of(tester.element(tile));
          final outline = find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.position == DecorationPosition.foreground &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border ==
                    Border.all(color: theme.colorScheme.onSurface, width: 2),
          );
          expect(find.descendant(of: tile, matching: outline), findsOneWidget);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      expect(actions, [
        'things',
        FeedKind.help,
        FeedKind.skill,
        FeedKind.event,
        FeedKind.purchase,
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('editor can reach errors and submit above a landscape keyboard', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 320));
    tester.view.devicePixelRatio = 1;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.view.reset);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final form = GlobalKey<FormState>();
    const error = 'Укажите полное название объявления';
    const action = 'Опубликовать объявление';
    var published = false;
    await tester.pumpWidget(
      _app(
        Form(
          key: form,
          child: EditorScaffold(
            title: 'Объявление',
            sections: [
              TextFormField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'Название'),
                validator: (value) => value!.isEmpty ? error : null,
              ),
              const TextField(
                decoration: InputDecoration(labelText: 'Описание'),
                minLines: 2,
                maxLines: 3,
              ),
            ],
            actions: [
              FilledButton(
                onPressed: () => published = form.currentState!.validate(),
                child: const Text(action),
              ),
            ],
          ),
        ),
        locale: const Locale('ru'),
        scale: 2,
      ),
    );
    final title = find.byType(TextFormField);
    await tester.tap(title);
    tester.view.viewInsets = const FakeViewPadding(bottom: 170);
    await tester.pumpAndSettle();

    final submit = find.widgetWithText(FilledButton, action);
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    expect(submit.hitTestable(), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(published, isFalse);
    await tester.ensureVisible(find.text(error));
    await tester.pumpAndSettle();
    expect(find.text(error).hitTestable(), findsOneWidget);

    await tester.enterText(title, 'Учебник');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    expect(published, isTrue);
    expect(controller.text, 'Учебник');
    expect(tester.takeException(), isNull);
  });
}

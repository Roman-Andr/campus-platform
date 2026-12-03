import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> chooseListingCategory(WidgetTester tester, Finder field) async {
  final dropdown = find.descendant(
    of: field,
    matching: find.byType(DropdownButton<String>),
    matchRoot: true,
  );
  final value = tester
      .widget<DropdownButton<String>>(dropdown)
      .items!
      .first
      .value;
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  final option = find.byElementPredicate((element) {
    final widget = element.widget;
    return widget is DropdownMenuItem<String> &&
        widget.value == value &&
        element.findAncestorWidgetOfExactType<Form>() == null;
  });
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
  expect(tester.widget<DropdownButton<String>>(dropdown).value, value);
}

Future<void> dismissListingKeyboard(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 100 && tester.view.viewInsets.bottom > 0; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.view.viewInsets.bottom, 0, reason: 'The IME must be hidden');
}

Future<void> submitListing(WidgetTester tester, Finder action) async {
  await dismissListingKeyboard(tester);
  await Scrollable.ensureVisible(tester.element(action), alignment: 0.5);
  await tester.pumpAndSettle();
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action);
}

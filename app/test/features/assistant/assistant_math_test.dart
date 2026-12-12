import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/presentation/assistant_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tex_math_flutter/tex_math_flutter.dart';

Future<void> _show(WidgetTester tester, String data) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 210,
          child: SingleChildScrollView(child: AssistantMarkdown(data)),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('renders inline and display math alongside Markdown', (
    tester,
  ) async {
    await tester.runAsync(TexMathFontBundle.loadMathFont);
    await _show(tester, r'''
# Campus math

Use **this** inline $x^2$ equation.

$$
\sum_{n=1}^5 \frac{n^2}{\sqrt{2}}
$$

$$a+b$$
''');
    await tester.pumpAndSettle();
    final formulas = tester.widgetList<TexMath>(find.byType(TexMath)).toList();
    expect(formulas.map((formula) => formula.displayMode), [
      TexMathDisplayMode.inline,
      TexMathDisplayMode.display,
      TexMathDisplayMode.display,
    ]);
    expect(formulas.map((formula) => formula.source), [
      'x^2',
      r'\sum_{n=1}^5 \frac{n^2}{\sqrt{2}}',
      'a+b',
    ]);
    expect(find.text('Campus math'), findsOneWidget);
    expect(find.text(r'$x^2$'), findsNothing);
    expect(find.text(r'$$a+b$$'), findsNothing);
    expect(find.textContaining(r'\sum_'), findsNothing);
    for (var i = 0; i < formulas.length; i++) {
      expect(tester.getSize(find.byType(TexMath).at(i)).width, greaterThan(0));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaves prices, escaped dollars and formulas in code literal', (
    tester,
  ) async {
    await _show(tester, r'''
It costs $5 and $10.

Escaped: \$x^2$.

Inline code: `$a^2$`.

~~~txt
$$
x^2
$$
~~~
''');
    expect(find.byType(TexMath), findsNothing);
    expect(find.text('It costs \$5 and \$10.'), findsOneWidget);
    expect(find.text('Escaped: \$x^2\$.'), findsOneWidget);
    expect(find.textContaining(r'$a^2$'), findsOneWidget);
    expect(find.text('\$\$\nx^2\n\$\$\n'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps incomplete and invalid formulas readable', (tester) async {
    await tester.runAsync(TexMathFontBundle.loadMathFont);
    await _show(tester, 'Partial \$x^2\n\n\$\$\na+b');
    expect(find.byType(TexMath), findsNothing);
    expect(find.text(r'Partial $x^2'), findsOneWidget);
    expect(find.textContaining('a+b'), findsOneWidget);

    await _show(tester, r'Bad $\frac{1}{$.');
    await tester.pumpAndSettle();
    expect(find.byType(TexMath), findsOneWidget);
    expect(find.text(r'$\frac{1}{$'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long formulas scroll within the viewport', (tester) async {
    await tester.runAsync(TexMathFontBundle.loadMathFont);
    final latex = List.filled(80, '123456').join('+');
    await _show(tester, '\$\$$latex\$\$');
    await tester.pumpAndSettle();
    final formula = find.byType(TexMath);
    final scroll = find.descendant(
      of: formula,
      matching: find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      ),
    );
    expect(scroll, findsOneWidget);
    expect(tester.getSize(formula).width, lessThanOrEqualTo(210));
    final state = tester.state<ScrollableState>(
      find.descendant(of: scroll, matching: find.byType(Scrollable)),
    );
    expect(state.position.maxScrollExtent, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}

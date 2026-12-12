import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tex_math_flutter/tex_math_flutter.dart';

import '../application/assistant_formula_syntax.dart';

const _options = TexMathOptions(
  packages: ['base', 'ams'],
  requireAllowlist: [],
  budgets: TexMathBudgets(
    maxInputLength: assistantFormulaMaxLength,
    maxMacroExpansions: 256,
    maxTokens: 4000,
    maxNestingDepth: 32,
    maxOutputItems: 4000,
  ),
);

Map<String, MarkdownElementBuilder> assistantMathBuilders() => {
  assistantInlineFormulaTag: _FormulaBuilder(display: false),
  assistantDisplayFormulaTag: _FormulaBuilder(display: true),
};

class _FormulaBuilder extends MarkdownElementBuilder {
  _FormulaBuilder({required this.display});

  final bool display;

  @override
  bool isBlockElement() => display;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final latex = element.attributes['latex']!;
    final source = element.attributes['source']!;
    final theme = Theme.of(context);
    final style = (parentStyle ?? theme.textTheme.bodyMedium)?.copyWith(
      color: parentStyle?.color ?? theme.colorScheme.onSurface,
    );
    if (display) {
      return TexMath.display(
        latex,
        options: _options,
        textStyle: style,
        errorBuilder: (_, _, _) => SelectableText(source),
        selectable: false,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          TexMathSpan(
            latex,
            options: _options,
            style: style,
            overflow: TexMathOverflow.scroll,
            errorBuilder: (_, _, _) => Text(source),
          ),
        ],
      ),
    );
  }
}

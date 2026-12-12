import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tex_math_flutter/tex_math_flutter.dart';

const _inline = 'campus-inline-math';
const _display = 'campus-display-math';
const _options = TexMathOptions(
  packages: ['base', 'ams'],
  requireAllowlist: [],
  budgets: TexMathBudgets(
    maxInputLength: 2000,
    maxMacroExpansions: 256,
    maxTokens: 4000,
    maxNestingDepth: 32,
    maxOutputItems: 4000,
  ),
);

final md.InlineSyntax assistantMathInlineSyntax = _InlineFormulaSyntax();
const md.BlockSyntax assistantMathBlockSyntax = _DisplayFormulaSyntax();

String? assistantSpeechLatex(md.Element element) =>
    element.tag == _inline || element.tag == _display
    ? element.attributes['latex']
    : null;

Map<String, MarkdownElementBuilder> assistantMathBuilders() => {
  _inline: _FormulaBuilder(display: false),
  _display: _FormulaBuilder(display: true),
};

md.Element _element(String tag, String latex, String source) =>
    md.Element.empty(tag)
      ..attributes['latex'] = latex
      ..attributes['source'] = source;

class _InlineFormulaSyntax extends md.InlineSyntax {
  _InlineFormulaSyntax()
    : super(
        // Exclude whitespace on the inner boundaries and digits after the
        // closing "$" so prices such as "$5 and $10" remain literal.
        r'\$(?![\s$])((?:\\[^\n]|[^\\$`\n]){0,1999}?(?:\\[^\n]|[^\\$`\s]))\$(?![0-9$])',
        startCharacter: 0x24,
      );

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final pos = startMatchPos ?? parser.pos;
    return (pos == 0 || parser.source[pos - 1] != r'$') &&
        super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(_element(_inline, match[1]!, match[0]!));
    return true;
  }
}

class _DisplayFormulaSyntax extends md.BlockSyntax {
  const _DisplayFormulaSyntax();

  static final _opener = RegExp(r'^ {0,3}\$\$(?!\$)(.*)$');
  static const _fence = r'$$';

  @override
  RegExp get pattern => _opener;

  @override
  bool canParse(md.BlockParser parser) => _match(parser) != null;

  @override
  md.Node? parse(md.BlockParser parser) {
    final match = _match(parser);
    if (match == null) return null;
    for (var i = 0; i < match.lineCount; i++) {
      parser.advance();
    }
    return _element(_display, match.latex, match.source);
  }

  ({String latex, String source, int lineCount})? _match(
    md.BlockParser parser,
  ) {
    final openingLine = parser.current.content;
    final opening = pattern.firstMatch(openingLine);
    if (opening == null) return null;
    final remainder = opening[1]!.trimRight();
    if (remainder.endsWith(_fence)) {
      final latex = remainder.substring(0, remainder.length - 2).trim();
      if (latex.isEmpty || latex.length > _options.budgets.maxInputLength) {
        return null;
      }
      return (latex: latex, source: openingLine, lineCount: 1);
    }
    // A multiline formula must start and end with standalone delimiters.
    // Without a closer the ordinary Markdown parser displays the raw text.
    if (remainder.isNotEmpty) return null;
    final lines = <String>[];
    var length = 0;
    for (var offset = 1; ; offset++) {
      final line = parser.peek(offset)?.content;
      if (line == null) return null;
      if (line.trim() == _fence) {
        final latex = lines.join('\n').trim();
        if (latex.isEmpty) return null;
        return (
          latex: latex,
          source: [openingLine, ...lines, line].join('\n'),
          lineCount: offset + 1,
        );
      }
      length += line.length + 1;
      if (length > _options.budgets.maxInputLength) return null;
      lines.add(line);
    }
  }
}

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

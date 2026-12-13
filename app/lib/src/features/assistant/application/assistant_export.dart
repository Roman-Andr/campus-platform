import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'assistant_formula_syntax.dart';

/// Local exports are projected from one visible answer, never its exchange.
class AssistantExportDocument {
  AssistantExportDocument(String answer, {required this.removedLink})
    : _nodes = _parse(answer);

  static const maxSourceCodeUnits = 48000;
  static const maxSourceLines = 1200;

  static bool supports(String answer) =>
      answer.length <= maxSourceCodeUnits &&
      const LineSplitter().convert(answer).length <= maxSourceLines;

  static List<md.Node> _parse(String answer) {
    if (!supports(answer)) {
      throw const FormatException('Assistant answer exceeds the export limit');
    }
    return md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: [assistantMathInlineSyntax],
      blockSyntaxes: const [assistantMathBlockSyntax],
      encodeHtml: false,
    ).parseLines(const LineSplitter().convert(answer));
  }

  final String removedLink;
  final List<md.Node> _nodes;

  late final List<List<List<String>>> tables = [
    for (final table in _tables(_nodes))
      [
        for (final row in _rows(table))
          row.map((cell) => _plain(cell).trim()).toList(growable: false),
      ],
  ];

  Uint8List markdown() =>
      utf8.encode('${_nodes.map(_markup).join('\n\n').trimRight()}\n');

  Uint8List csv(int tableIndex) => utf8.encode(
    '\ufeff${tables[tableIndex].map((row) => row.map(_csvCell).join(',')).join('\r\n')}\r\n',
  );

  @visibleForTesting
  Iterable<({String text, bool heading})> get pdfBlocks sync* {
    for (final node in _nodes) {
      final text = _plain(node).trimRight();
      if (text.isNotEmpty) yield (text: text, heading: _heading(node));
    }
  }

  Future<Uint8List> pdf({required String title}) async {
    final regular = await rootBundle.load(
      'assets/fonts/manrope/Manrope-400.ttf',
    );
    final bold = await rootBundle.load('assets/fonts/manrope/Manrope-700.ttf');
    final regularGlyphs = TtfParser(regular).charToGlyphIndexMap;
    final boldGlyphs = TtfParser(bold).charToGlyphIndexMap;
    final document = pw.Document(title: title);
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        maxPages: 64,
        theme: pw.ThemeData.withFont(
          base: pw.Font.ttf(regular),
          bold: pw.Font.ttf(bold),
        ),
        build: (_) {
          final blocks = <pw.Widget>[];
          for (final (:text, :heading) in pdfBlocks) {
            blocks.add(
              pw.Text(
                _fontText(text, heading ? boldGlyphs : regularGlyphs),
                overflow: pw.TextOverflow.span,
                style: pw.TextStyle(
                  fontSize: heading ? 16 : 11,
                  fontWeight: heading
                      ? pw.FontWeight.bold
                      : pw.FontWeight.normal,
                ),
              ),
            );
            blocks.add(pw.SizedBox(height: 8));
          }
          return blocks;
        },
      ),
    );
    return document.save();
  }

  String _safe(String value) => value
      .replaceAll(_hiddenControls, '')
      .replaceAll(_linkAddress, removedLink)
      .replaceAllMapped(_addressToken, (match) {
        final token = match[0]!;
        final slash = token.indexOf(_relativePathStart);
        if (slash < 0) return token;
        final query = token.indexOf(_queryStart, slash + 1);
        if (query < 0 || !_signedQuery.hasMatch(token.substring(query + 1))) {
          return token;
        }
        return '${token.substring(0, slash)}$removedLink';
      });

  String _plain(md.Node node) {
    if (node is! md.Element) return _safe(node.textContent);
    if (assistantFormulaSource(node) case final source?) return _safe(source);
    final children = node.children ?? const <md.Node>[];
    return switch (node.tag) {
      'input' => _checkbox(node),
      'img' => _safe(node.attributes['alt'] ?? ''),
      'br' => '\n',
      'hr' => '---',
      'table' => _rows(
        node,
      ).map((row) => row.map(_plain).join(' | ')).join('\n'),
      'ul' || 'ol' => _list(node, _plainItems),
      'blockquote' => _plainItems(
        children,
      ).split('\n').map((line) => '> $line').join('\n'),
      'li' => _plainItems(children),
      _ => children.map(_plain).join(),
    };
  }

  String _plainItems(List<md.Node> children) => [
    for (final node in children)
      if (node is md.Element && (node.tag == 'p' || node.tag == 'pre'))
        '${_plain(node)}\n'
      else
        _plain(node),
  ].join().trimRight();

  String _markup(md.Node node) {
    if (node is! md.Element) return _escape(_safe(node.textContent));
    if (assistantFormulaSource(node) case final source?) {
      // Markdown viewers need not implement our TeX grammar. In those
      // viewers a raw dollar block could activate embedded images or HTML.
      return _code(
        _safe(source),
        block: node.tag == assistantDisplayFormulaTag,
      );
    }
    final children = node.children ?? const <md.Node>[];
    String content() => children.map(_markup).join();
    if (_heading(node)) return "${'#' * int.parse(node.tag[1])} ${content()}";
    return switch (node.tag) {
      // Export link/image labels, never their destination or reference titles.
      'img' => _escape(_safe(node.attributes['alt'] ?? '')),
      'strong' => '**${content()}**',
      'em' => '*${content()}*',
      'del' => '~~${content()}~~',
      'br' => '  \n',
      'hr' => '---',
      'pre' => _code(_safe(node.textContent), block: true),
      'code' => _code(_safe(node.textContent)),
      'blockquote' =>
        children
            .map(_markup)
            .join('\n\n')
            .split('\n')
            .map((l) => '> $l')
            .join('\n'),
      'ol' || 'ul' => _list(node, _markupItems),
      'table' => _markupTable(node),
      'input' => _checkbox(node),
      _ => content(),
    };
  }

  String _markupItems(List<md.Node> nodes) {
    final output = StringBuffer();
    var endsInLine = true;
    for (final node in nodes) {
      final block =
          node is md.Element &&
          (_heading(node) || _listBlockTags.contains(node.tag));
      if (block && !endsInLine) output.writeln();
      final text = _markup(node);
      output.write(text);
      if (block && !text.endsWith('\n')) output.writeln();
      endsInLine = block || text.endsWith('\n');
    }
    return output.toString().trimRight();
  }

  String _markupTable(md.Element table) {
    final rows = _rows(table).toList();
    if (rows.isEmpty || rows.first.isEmpty) return '';
    String row(List<md.Element> cells) =>
        '| ${cells.map((cell) => _tableCellMarkup(_markup(cell))).join(' | ')} |';
    return [
      row(rows.first),
      '| ${List.filled(rows.first.length, '---').join(' | ')} |',
      ...rows.skip(1).map(row),
    ].join('\n');
  }
}

final _linkAddress = RegExp(
  r'''(?:(?:https?|ftp|s3|file|content)://|\b(?:blob|data):|\bwww\.|//(?=[a-z\d.-]+\.[a-z]))[^\s<>"`]+''',
  caseSensitive: false,
);
// Scan each candidate once; a long slash-filled code line should not
// restart a greedy relative-URL search at every slash.
final _addressToken = RegExp(r'''[^\s<>"`]+''');
final _relativePathStart = RegExp(r'/|%2f', caseSensitive: false);
final _queryStart = RegExp(r'\?|%3f', caseSensitive: false);
final _signedQuery = RegExp(
  r'(?:signature|sig|token|x-amz-[a-z-]+)(?:=|%3d)',
  caseSensitive: false,
);
final _hiddenControls = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
);
final _tablePipe = RegExp(r'(\\*)\|');
final _markdownPunctuation = RegExp(r'[\\`*_{}\[\]()#+\-.!<>|~$]');
final _leadingSpace = RegExp(
  r'^[\s\x00-\x20\x7f-\x9f\u00a0\u2000-\u200f\u2028-\u202f\u205f\u2060-\u206f\u3000\ufeff]*',
);
final _formulaLead = RegExp(r'^[=+\-@＝＋－＠]');
final _controlLead = RegExp(r'^[\t\r\n]');
final _headingTag = RegExp(r'^h[1-6]$');
const _listBlockTags = {
  'p',
  'pre',
  'blockquote',
  'ul',
  'ol',
  'table',
  'hr',
  assistantDisplayFormulaTag,
};

String _checkbox(md.Element node) =>
    node.attributes['checked'] == null ? '[ ] ' : '[x] ';

bool _heading(md.Node node) =>
    node is md.Element && _headingTag.hasMatch(node.tag);

String _tableCellMarkup(String value) => value
    .replaceAll('\n', ' ')
    .replaceAllMapped(
      _tablePipe,
      (match) => match[1]!.length.isOdd ? match[0]! : '${match[1]}\\|',
    );

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAllMapped(_markdownPunctuation, (match) => '\\${match[0]}');

String _code(String source, {bool block = false}) {
  var length = block ? 3 : 1;
  for (final match in RegExp(r'`+').allMatches(source)) {
    if (match[0]!.length >= length) length = match[0]!.length + 1;
  }
  final fence = '`' * length;
  return block
      ? '$fence\n${source.trimRight()}\n$fence'
      : '$fence $source $fence';
}

String _list(md.Element list, String Function(List<md.Node>) render) {
  final children = (list.children ?? const <md.Node>[])
      .whereType<md.Element>()
      .toList(growable: false);
  final start = int.tryParse(list.attributes['start'] ?? '') ?? 1;
  return [
    for (var i = 0; i < children.length; i++)
      _indented(
        list.tag == 'ol' ? '${start + i}. ' : '- ',
        render(children[i].children ?? const []),
      ),
  ].join('\n');
}

String _indented(String prefix, String value) {
  final lines = value.split('\n');
  return [
    '$prefix${lines.first}',
    for (final line in lines.skip(1)) '${' ' * prefix.length}$line',
  ].join('\n');
}

Iterable<md.Element> _tables(List<md.Node> nodes) sync* {
  for (final node in nodes.whereType<md.Element>()) {
    if (node.tag == 'table') {
      yield node;
    } else {
      yield* _tables(node.children ?? const []);
    }
  }
}

Iterable<List<md.Element>> _rows(md.Element table) sync* {
  for (final section
      in (table.children ?? const <md.Node>[]).whereType<md.Element>()) {
    if (section.tag != 'thead' && section.tag != 'tbody') continue;
    for (final row
        in (section.children ?? const <md.Node>[]).whereType<md.Element>()) {
      if (row.tag != 'tr') continue;
      yield [
        for (final cell
            in (row.children ?? const <md.Node>[]).whereType<md.Element>())
          if (cell.tag == 'th' || cell.tag == 'td') cell,
      ];
    }
  }
}

String _csvCell(String value) {
  final formula =
      _controlLead.hasMatch(value) ||
      _formulaLead.hasMatch(value.replaceFirst(_leadingSpace, ''));
  final literal = formula ? "'$value" : value;
  return '"${literal.replaceAll('"', '""')}"';
}

String _fontText(String text, Map<int, int> glyphs) => text.runes.map((rune) {
  if (rune == 9) return '    ';
  if (rune == 10 || glyphs.containsKey(rune)) return String.fromCharCode(rune);
  return '[U+${rune.toRadixString(16).toUpperCase()}]';
}).join();

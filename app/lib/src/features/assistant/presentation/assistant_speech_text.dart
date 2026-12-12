import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import '../../../core/l10n/l10n.dart';
import 'assistant_math.dart';

const _answerBudget = 24000;
const _utteranceBudget = 260;
const _chunkBudget = 160;

/// Projection of one visible completed answer for a local speech service.
/// Returns null for content that exceeds the playback budget.
List<String>? assistantSpeechChunks(String answer, AppLocalizations l10n) {
  if (answer.length > _answerBudget) return null;
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    inlineSyntaxes: [assistantMathInlineSyntax],
    blockSyntaxes: const [assistantMathBlockSyntax],
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(answer));
  final text = nodes.map((node) => _read(node, l10n)).join('\n').trim();
  if (text.length > _answerBudget) return null;
  if (text.isEmpty) return const [];
  final chunks = <String>[];
  for (final segment in const LineSplitter().convert(text)) {
    final line = StringBuffer();
    for (final word in segment.trim().split(_whitespace)) {
      if (word.isEmpty) continue;
      final nextLength = line.length + (line.isEmpty ? 0 : 1) + word.length;
      if (nextLength > _utteranceBudget && line.isNotEmpty) {
        chunks.add(line.toString());
        line.clear();
      }
      if (word.length <= _utteranceBudget) {
        if (line.isNotEmpty) line.write(' ');
        line.write(word);
        continue;
      }
      // Split even an unbroken word without separating surrogate pairs.
      for (final rune in word.runes) {
        final scalar = String.fromCharCode(rune);
        if (line.length + scalar.length > _utteranceBudget) {
          chunks.add(line.toString());
          line.clear();
        }
        line.write(scalar);
      }
    }
    if (line.isNotEmpty) chunks.add(line.toString());
    if (chunks.length > _chunkBudget) return null;
  }
  return chunks;
}

String _read(md.Node node, AppLocalizations l10n) {
  if (node is! md.Element) return _safe(node.textContent);
  if (assistantSpeechLatex(node) case final latex?) {
    return ' ${_readFormula(latex, l10n)} ';
  }
  final children = node.children ?? const <md.Node>[];
  String plain() => children.map((child) => _read(child, l10n)).join();
  return switch (node.tag) {
    'img' => _safe(node.attributes['alt'] ?? ''),
    'pre' || 'code' => ' ${l10n.assistantSpeechCode} ',
    'br' || 'hr' => '\n',
    'td' || 'th' => '${plain()}; ',
    'p' ||
    'li' ||
    'tr' ||
    'h1' ||
    'h2' ||
    'h3' ||
    'h4' ||
    'h5' ||
    'h6' => '${plain()}\n',
    _ => plain(),
  };
}

String _readFormula(String latex, AppLocalizations l10n) {
  final ru = l10n.localeName.startsWith('ru');
  if (_fraction.firstMatch(latex) case final match?) {
    return ru
        ? '${match[1]} делить на ${match[2]}'
        : '${match[1]} over ${match[2]}';
  }
  if (_root.firstMatch(latex) case final match?) {
    return ru
        ? 'квадратный корень из ${match[1]}'
        : 'square root of ${match[1]}';
  }
  if (!_simpleFormula.hasMatch(latex)) return l10n.assistantSpeechFormula;
  final operators = ru
      ? {
          '+': 'плюс',
          '-': 'минус',
          '=': 'равно',
          '/': 'делить на',
          '*': 'умножить на',
          '^': 'в степени',
        }
      : {
          '+': 'plus',
          '-': 'minus',
          '=': 'equals',
          '/': 'divided by',
          '*': 'times',
          '^': 'to the power of',
        };
  return latex.replaceAllMapped(
    _operator,
    (match) => ' ${operators[match[0]]} ',
  );
}

String _safe(String value) => value
    .replaceAll(_hiddenControls, '')
    .replaceAll(_htmlComments, ' ')
    .replaceAll(_htmlBlock, ' ')
    .replaceAll(_htmlTag, ' ')
    .replaceAll(_address, ' ')
    .replaceAllMapped(_addressToken, (match) {
      final token = match[0]!;
      final slash = token.indexOf(_relativePathStart);
      if (slash < 0) return token;
      final query = token.indexOf(_queryStart, slash + 1);
      if (query < 0 || !_signedQuery.hasMatch(token.substring(query + 1))) {
        return token;
      }
      return '${token.substring(0, slash)} ';
    })
    .replaceAll(_potentialRawTex, ' ');

final _whitespace = RegExp(r'\s+');
final _fraction = RegExp(r'^\\frac\{(\d{1,8})\}\{(\d{1,8})\}$');
final _root = RegExp(r'^\\sqrt\{(\d{1,8})\}$');
final _simpleFormula = RegExp(r'^[A-Za-z0-9][A-Za-z0-9\s+\-=/*.()^]*$');
final _operator = RegExp(r'[+\-=/*^]');
final _hiddenControls = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
);
final _htmlComments = RegExp(r'<!--[\s\S]*?(?:-->|$)');
final _htmlBlock = RegExp(
  r'<(?:script|style)\b[^>]*>[\s\S]*?</(?:script|style)>',
  caseSensitive: false,
);
final _htmlTag = RegExp(r'</?[a-z][^<>]*>', caseSensitive: false);
final _address = RegExp(
  r'''(?:(?:https?|ftp|file|content|s3)://|(?:data|blob|mailto):|\bwww\.|(?://|%2f%2f)(?=[a-z\d\[]))[^\s<>"'`]+''',
  caseSensitive: false,
);
// Scan each token once instead of retrying a greedy URL pattern at every
// slash in a long model-generated line.
final _addressToken = RegExp(r'''[^\s<>"'`]+''');
final _relativePathStart = RegExp(r'/|%2f', caseSensitive: false);
final _queryStart = RegExp(r'\?|%3f', caseSensitive: false);
final _signedQuery = RegExp(
  r'(?:signature|sig|token|x-amz-[a-z-]+)(?:=|%3d)',
  caseSensitive: false,
);

// Incomplete markup is displayed by the renderer but should not be dictated
// as TeX control characters. Text accompanying the unfinished math remains.
final _potentialRawTex = RegExp(r'\\[a-zA-Z]+|\$\$');

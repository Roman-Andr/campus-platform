import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/application/assistant_export.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_answer_export.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

const _answer = r'''
# Campus / Кампус

Choose **one**. See [map](https://files.example.test/go?X-Amz-Signature=secret).

![Photo alt](https://files.example.test/img?token=hidden)

Formula $x^2$.

$$1+2$$

| First | Result |
| --- | --- |
| alpha | 17 |

A separate table:

- Keep **inline** formatting.
  - Keep nested items.

| Second | Value |
| --- | --- |
| =SUM(1,2) | a "quote" |
| @cmd | +NO |
| －10 | -1 |

Raw <https://files.example.test/another?token=private>.

```
https://files.example.test/raw()?token=not-for-export
/api/v1/files/a?signature=also-hidden
```
''';

AssistantExportDocument _document(String answer) =>
    AssistantExportDocument(answer, removedLink: '[link omitted]');

class _ExportHistory implements AssistantApi {
  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) async => AssistantHistory.fromJson({
    'items': [
      {
        'id': 'complete-1',
        'created_at': '2026-12-03T10:00:00Z',
        'prompt': 'PROMPT ONLY',
        'answer':
            '| First |\n| --- |\n| 17 |\n\n'
            'Between tables.\n\n| Second |\n| --- |\n| 27 |',
        'read_calls': ['NOT IN EXPORT'],
        'tokens': 32,
        'listing_ids': <String>[],
      },
    ],
    'next_page': null,
    'provider_consent_required': false,
    'message_max_chars': 2000,
  });

  @override
  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => throw UnimplementedError();

  @override
  Future<AssistantActionCard> selectMeetingOption(
    String turnId,
    String choiceId,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) async => throw UnimplementedError();

  @override
  Future<AssistantActionCard> resolve(
    AssistantActionCard card,
    AssistantDecision decision,
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) => throw UnimplementedError();

  @override
  Stream<AssistantUpdate> send(
    String text,
    String key,
    CancelToken cancel, {
    List<String> photoIds = const [],
    String? conversationId,
    AssistantContextRef? context,
  }) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Markdown preserves readable formatting and omits link addresses', () {
    final markdown = utf8.decode(_document(_answer).markdown());
    expect(markdown, contains('# Campus / Кампус'));
    expect(markdown, contains('**one**'));
    expect(markdown, contains('- Keep **inline** formatting'));
    expect(markdown, contains('  - Keep nested items'));
    expect(markdown, contains('See map'));
    expect(markdown, contains('Photo alt'));
    expect(markdown, contains(r'$x^2$'));
    expect(markdown, contains(r'$$1+2$$'));
    expect(markdown, contains('| First | Result |'));
    expect(markdown, contains('| Second | Value |'));
    expect(markdown, isNot(contains('https://')));
    expect(markdown, isNot(contains('secret')));
    expect(markdown, isNot(contains('token=')));
    expect(markdown, isNot(contains('signature=')));
  });

  test('formula source stays inert in plain GitHub Markdown', () {
    const answer =
        r'''
Inline $<img src="/hidden-inline">$.

$$
<img src="/hidden-block">
![hidden](../relative/image)
[private link](/private/target)
```
$$
'''
        '\nDisguised: `h\u200bttps://signed.example.test/file?token=abc`.';
    final markdown = utf8.decode(_document(answer).markdown());
    final html = md.markdownToHtml(
      markdown,
      extensionSet: md.ExtensionSet.gitHubFlavored,
    );
    expect(html, contains('&lt;img'));
    expect(html, isNot(contains('<img')));
    expect(html, isNot(contains('<a href')));
    expect(html, isNot(contains('signed.example.test')));
    expect(markdown, isNot(contains('token=abc')));
    expect(markdown, isNot(contains('\u200b')));
  });

  test('tight nested lists keep display formula fences on their own lines', () {
    const answer = r'''
- Outer item
  - Adjacent **text**
    $$
    <img src="/hidden-nested">
    [relative](/private/link)
    ```
    $$
  - Next item
''';
    final markdown = utf8.decode(_document(answer).markdown());
    expect(markdown, contains('Adjacent **text**\n    ````'));
    final html = md.markdownToHtml(
      markdown,
      extensionSet: md.ExtensionSet.gitHubFlavored,
    );
    expect(html, contains('&lt;img'));
    expect(html, contains('Next item'));
    expect(html, isNot(contains('<img')));
    expect(html, isNot(contains('<a href')));
  });

  test('rejects oversized exports before Markdown or PDF processing', () {
    final tooManyChars = 'я' * (AssistantExportDocument.maxSourceCodeUnits + 1);
    final tooManyLines = 'row\n' * (AssistantExportDocument.maxSourceLines + 1);
    expect(AssistantExportDocument.supports(tooManyChars), isFalse);
    expect(AssistantExportDocument.supports(tooManyLines), isFalse);
    expect(() => _document(tooManyChars), throwsFormatException);
    expect(() => _document(tooManyLines), throwsFormatException);
  });

  test('CSV is one selected table with inert formula cells', () {
    final document = _document(_answer);
    expect(document.tables, hasLength(2));
    final bytes = document.csv(1);
    expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
    final csv = utf8.decode(bytes, allowMalformed: false);
    expect(
      csv,
      '"Second","Value"\r\n'
      "\"'=SUM(1,2)\",\"a \"\"quote\"\"\"\r\n"
      "\"'@cmd\",\"'+NO\"\r\n"
      "\"'－10\",\"'-1\"\r\n",
    );
    expect(csv, isNot(contains('First')));
    expect(csv, isNot(contains('separate table')));
  });

  test('PDF embeds Unicode font and paginates long readable text', () async {
    final repeated = List.filled(
      170,
      'Кампус Campus: ${'длинная' * 18}',
    ).join('\n\n');
    final doc = _document('$_answer\n\n$repeated');
    final pdf = latin1.decode(
      await doc.pdf(title: 'Кампус'),
      allowInvalid: true,
    );
    expect(pdf, startsWith('%PDF-'));
    expect(pdf, contains('/ToUnicode'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, greaterThan(1));
    expect(pdf, isNot(contains('/URI')));
    expect(pdf, isNot(contains('files.example.test')));
  });

  testWidgets(
    'selecting a table exports only its values from completed answer',
    (tester) async {
      final saved =
          <({String name, AssistantExportFormat format, String text})>[];
      var chooserAttempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            networkStatusProvider.overrideWithValue(false),
            assistantApiProvider.overrideWithValue(_ExportHistory()),
            assistantExportSaverProvider.overrideWithValue((
              name,
              format,
              bytes,
            ) async {
              chooserAttempts += 1;
              if (chooserAttempts == 1) {
                return AssistantExportSaveResult.cancelled;
              }
              saved.add((name: name, format: format, text: utf8.decode(bytes)));
              return AssistantExportSaveResult.saved;
            }),
          ],
          child: const MaterialApp(
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: AssistantScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final export = find.text('Export answer');
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      final second = find.text('Save table 2 as CSV');
      await tester.ensureVisible(second);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      expect(second, findsOneWidget);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(second, findsNothing);

      expect(saved.single.name, 'campus-assistant-table-2');
      expect(saved.single.format, AssistantExportFormat.csv);
      expect(saved.single.text, '"Second"\r\n"27"\r\n');
      expect(saved.single.text, isNot(contains('PROMPT')));
      expect(saved.single.text, isNot(contains('NOT IN EXPORT')));
    },
  );
}

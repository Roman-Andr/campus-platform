import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
};

const _exchange = {
  'id': 'exchange-1',
  'created_at': '2026-12-03T10:00:00Z',
  'prompt': 'Hello',
  'answer': 'Early reply',
  'tokens': 32,
  'listing_ids': <Object?>[],
  'read_calls': <Object?>[],
};

Uint8List _frame(String name, Map<String, Object?> data) =>
    utf8.encode('event: $name\r\ndata: ${jsonEncode(data)}\r\n\r\n');

ResponseBody _stream(Stream<Uint8List> stream) => ResponseBody(
  stream,
  200,
  headers: {
    Headers.contentTypeHeader: ['text/event-stream'],
  },
);

AssistantApi _api(FakeHttpAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return AssistantApi(CampusApi(dio).assistant);
}

void main() {
  test('decodes split UTF-8 frames and the terminal Problem Details', () async {
    final adapter = FakeHttpAdapter();
    final bytes = _frame('delta', {'text': 'Ответ'});
    final split = bytes.indexOf(0xd0) + 1;
    adapter.route(
      (_) => _stream(
        Stream.fromIterable([
          bytes.sublist(0, split),
          bytes.sublist(split),
          _frame('error', {
            'problem': {
              'type': 'urn:problem:campus:ai-quota-exceeded',
              'title': 'AI quota exceeded',
              'status': 429,
              'code': 'ai-quota-exceeded',
            },
          }),
        ]),
      ),
    );
    await expectLater(
      _api(adapter).send('Hello', 'send-key', CancelToken()),
      emitsInOrder([
        isA<AssistantDelta>().having((delta) => delta.text, 'text', 'Ответ'),
        emitsError(
          isA<ProblemFailure>().having(
            (error) => error.code,
            'code',
            ProblemCode.aiQuotaExceeded,
          ),
        ),
        emitsDone,
      ]),
    );
    expect(adapter.sent.single.headers['Idempotency-Key'], 'send-key');
  });

  testWidgets('renders the first delta while the stream is still open', (
    tester,
  ) async {
    final stream = StreamController<Uint8List>();
    var cleared = false;
    final adapter = FakeHttpAdapter()
      ..route((options) {
        switch (options.method) {
          case 'GET':
            return jsonBody(200, _history);
          case 'DELETE':
            cleared = true;
            return jsonBody(204, {});
          default:
            return _stream(stream.stream);
        }
      });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [assistantApiProvider.overrideWithValue(_api(adapter))],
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
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    final composer = tester.widget<TextField>(find.byType(TextField));
    expect(composer.enabled, isTrue);
    expect(composer.controller?.text, 'Hello');
    final send = find.widgetWithIcon(IconButton, Icons.send);
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    await tester.tap(send);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    stream.add(_frame('delta', {'text': 'Early'}));
    await tester.pump();
    await tester.pump();
    expect(adapter.sent.map((request) => request.method), contains('POST'));
    Finder reply(String text) => find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == text,
    );
    expect(reply('Early'), findsOneWidget);
    expect(reply('Early reply'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    stream.add(_frame('delta', {'text': ' reply'}));
    stream.add(_frame('done', {'exchange': _exchange}));
    unawaited(stream.close());
    await tester.pumpAndSettle();
    expect(reply('Early reply'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
    await tester.pumpAndSettle();
    expect(cleared, isTrue);
    expect(reply('Early reply'), findsNothing);
  });
}

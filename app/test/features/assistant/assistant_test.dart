import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../listings/fixtures.dart';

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
  'listing_ids': ['listing-1'],
  'read_calls': ['Read a listing'],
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
          _frame('read_call', {'function': 'Read a listing'}),
          _frame('listing', {'listing_id': 'listing-1'}),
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
        isA<AssistantReadCall>().having(
          (call) => call.name,
          'name',
          'Read a listing',
        ),
        isA<AssistantListing>().having(
          (listing) => listing.id,
          'id',
          'listing-1',
        ),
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
    final api = _AssistantFixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantApiProvider.overrideWithValue(api),
          listingProvider('listing-1').overrideWith(
            (ref) async => ListingOutput.fromJson({
              ...listingJson(id: 'listing-1'),
              'title': 'Campus bicycle',
            }),
          ),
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
    api.add(const AssistantDelta('Early'));
    api.add(const AssistantReadCall('Read a listing'));
    api.add(const AssistantListing('listing-1'));
    await tester.pump();
    await tester.pump();
    expect(api.prompts, ['Hello']);
    Finder reply(String text) => find.byWidgetPredicate(
      (widget) => widget is SelectableText && widget.data == text,
    );
    expect(reply('Early'), findsOneWidget);
    expect(find.textContaining('Read a listing'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Campus bicycle'), findsOneWidget);
    expect(reply('Early reply'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    api.add(const AssistantDelta(' reply'));
    api.finish(AssistantExchange.fromJson(_exchange));
    await tester.pumpAndSettle();
    expect(reply('Early reply'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Campus bicycle'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
    await tester.pumpAndSettle();
    expect(api.cleared, isTrue);
    expect(reply('Early reply'), findsNothing);
  });
}

class _AssistantFixture implements AssistantApi {
  final _updates = StreamController<AssistantUpdate>();
  final prompts = <String>[];
  bool cleared = false;

  void add(AssistantUpdate update) => _updates.add(update);

  void finish(AssistantExchange exchange) {
    _updates.add(AssistantDone(exchange));
    unawaited(_updates.close());
  }

  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
  }) async => AssistantHistory.fromJson(_history);

  @override
  Stream<AssistantUpdate> send(String text, String key, CancelToken cancel) {
    prompts.add(text);
    return _updates.stream;
  }

  @override
  Future<void> clear(String key, CancelToken cancel) async => cleared = true;
}

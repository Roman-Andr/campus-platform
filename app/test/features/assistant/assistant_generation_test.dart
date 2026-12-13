import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_conversation_api.dart';
import 'package:campus/src/features/assistant/data/assistant_pins_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_answer_export.dart';
import 'package:campus/src/features/assistant/presentation/assistant_conversations.dart';
import 'package:campus/src/features/assistant/presentation/assistant_read_aloud.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _url = '/api/v1/me/assistant/messages';
const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
};

class _Stream {
  _Stream() {
    _frames = StreamController(
      onCancel: () async {
        cancelled = true;
        await cancellationBarrier?.future;
      },
    );
  }

  late final StreamController<Uint8List> _frames;
  bool cancelled = false;
  Completer<void>? cancellationBarrier;

  ResponseBody get body => ResponseBody(
    _frames.stream,
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream'],
    },
  );

  void _emit(String name, Map<String, Object?> data) {
    _frames.add(utf8.encode('event: $name\ndata: ${jsonEncode(data)}\n\n'));
  }

  void delta(String fragment) => _emit('delta', {'text': fragment});

  void finish(String id, String prompt) {
    _emit('done', {
      'exchange': {
        'id': id,
        'created_at': '2026-12-03T10:00:00Z',
        'prompt': prompt,
        'answer': 'Completed answer $id',
        'tokens': 32,
        'read_calls': <String>[],
        'listing_ids': <String>[],
      },
    });
    unawaited(_frames.close());
  }
}

class _Harness {
  Map<String, Object?> history = _history;
  final adapter = FakeHttpAdapter();
  final attempts = <_Stream>[];

  Iterable<SentRequest> get sends =>
      adapter.sent.where((request) => request.method == 'POST');

  Future<void> mount(WidgetTester tester, {String? conversationId}) async {
    adapter.route((request) {
      if (request.method == 'GET' && request.path == _url) {
        return jsonBody(200, history);
      }
      if (request.method == 'GET' &&
          request.path == '/api/v1/me/assistant/conversations') {
        return jsonBody(200, {'items': <Object?>[], 'next_page': null});
      }
      if (request.method == 'POST' && request.path == _url) {
        final attempt = _Stream();
        attempts.add(attempt);
        return attempt.body;
      }
      throw StateError('Unexpected request: ${request.method} ${request.path}');
    });
    final dio = Dio()..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          networkStatusProvider.overrideWithValue(true),
          assistantApiProvider.overrideWithValue(
            AssistantApi(CampusApi(dio).assistant),
          ),
          assistantPinsApiProvider.overrideWithValue(
            AssistantPinsApi(CampusApi(dio).assistant),
          ),
          assistantConversationApiProvider.overrideWithValue(
            AssistantConversationApi(CampusApi(dio).assistant),
          ),
        ],
        child: MaterialApp(
          theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: AssistantScreen(conversationId: conversationId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

final _field = find.byType(TextField);
final _send = find.widgetWithIcon(IconButton, Icons.send);
final _stop = find.widgetWithIcon(IconButton, Icons.stop);
final _edit = find.text('Edit and retry');

String _draft(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

Future<void> _enter(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump();
}

Future<void> _submit(WidgetTester tester, _Harness app) async {
  final expected = app.attempts.length + 1;
  expect(tester.widget<IconButton>(_send).onPressed, isNotNull);
  await tester.tap(_send);
  for (var i = 0; i < 10 && app.attempts.length < expected; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(
    app.attempts,
    hasLength(expected),
    reason: app.adapter.sent.map((r) => '${r.method} ${r.path}').join(', '),
  );
}

Map<String, Object?> _saved(String id) => {
  'id': id,
  'created_at': '2026-12-12T10:00:00Z',
  'prompt': 'Question',
  'answer': 'Completed answer',
  'tokens': 32,
  'read_calls': <String>[],
  'listing_ids': <String>[],
};

void main() {
  testWidgets('export preserves a retry between streamed fragments', (
    tester,
  ) async {
    final app = _Harness()
      ..history = {
        ..._history,
        'items': [_saved('old')],
      };
    await app.mount(tester);
    await _enter(tester, 'New prompt');
    await _submit(tester, app);
    final stream = app.attempts.single;
    stream.delta('First fragment');
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('Export answer'));
    await tester.tap(find.text('Export answer'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    stream.delta(' second fragment');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('First fragment'), findsOneWidget);
    await tester.tap(_edit);
    await tester.pump();
    expect(_draft(tester), 'New prompt');
  });

  for (final partial in ['', 'Completed']) {
    testWidgets('refresh retains a stopped request despite a matching turn '
        '(${partial.isEmpty ? 'no delta' : 'same prefix'})', (tester) async {
      final app = _Harness()
        ..history = {
          ..._history,
          'items': [_saved('old')],
        };
      await app.mount(tester);
      await _enter(tester, 'Question');
      await _submit(tester, app);
      final key = app.sends.single.headers['Idempotency-Key'];
      if (partial.isNotEmpty) {
        app.attempts.single.delta(partial);
        await tester.pump();
        await tester.pump();
      }
      await tester.tap(_stop);
      await tester.pumpAndSettle();

      // A newer turn with the same prompt and answer prefix can belong to a
      // different request (for example from a second tab). Nor is the saved
      // response for our own request proof until its actual receipt.
      app.history = {
        ..._history,
        'items': [
          {..._saved('other-tab'), 'answer': 'Completed in another tab'},
          {..._saved('saved'), 'answer': 'Completed answer saved'},
          _saved('old'),
        ],
      };
      unawaited(
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show(),
      );
      await tester.pumpAndSettle();
      final history = find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable && widget.axisDirection == AxisDirection.up,
        ),
      );
      Future<void> expectHistoryAnswer(String answer) async {
        final reply = find.text(answer);
        // History is lazy and the bookmark controls make each turn taller.
        await tester.scrollUntilVisible(
          reply.hitTestable(),
          100,
          scrollable: history,
        );
        await tester.pumpAndSettle();
        expect(reply, findsOneWidget);
        expect(reply.hitTestable(), findsOneWidget);
      }

      expect(find.textContaining('Response stopped'), findsOneWidget);
      await expectHistoryAnswer('Completed in another tab');
      await expectHistoryAnswer('Completed answer saved');

      await tester.ensureVisible(_edit);
      await tester.tap(_edit);
      await tester.pump();
      expect(_draft(tester), 'Question');
      await _submit(tester, app);
      expect(app.sends.last.headers['Idempotency-Key'], key);
      app.attempts.last.finish('saved', 'Question');
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(history).position;
      position.jumpTo(position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(find.textContaining('Response stopped'), findsNothing);
      await expectHistoryAnswer('Completed answer saved');
      await expectHistoryAnswer('Completed in another tab');
    });
  }

  testWidgets(
    'pin jump bypasses a long stopped reply and restores it on return',
    (tester) async {
      const pins = {
        'limit': 5,
        'items': [
          {
            'turn_id': 'old',
            'part': 'answer',
            'pinned_at': '2026-12-12T11:00:00Z',
            'preview': 'Old pin',
          },
        ],
      };
      final app = _Harness()..history = {..._history, 'pins': pins};
      await app.mount(tester);
      await _enter(tester, 'New question');
      await _submit(tester, app);
      app.attempts.single.delta('Long reply\n' * 200);
      await tester.pump();
      await tester.pump();
      await tester.tap(_stop);
      await tester.pumpAndSettle();
      app.history = {
        ..._history,
        'pins': pins,
        'items': [_saved('old')],
      };
      await tester.tap(find.text('Pinned messages (1/5)'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<AssistantPin>, 'Old pin'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Completed answer').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Back to latest messages'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Response stopped'), findsOneWidget);
    },
  );

  testWidgets('Stop cancels the wire stream and keeps a local partial answer', (
    tester,
  ) async {
    final app = _Harness();
    await app.mount(tester);
    await _enter(tester, 'Find my room');
    await _submit(tester, app);

    final stopped = app.attempts.single;
    final delayedTeardown = Completer<void>();
    addTearDown(delayedTeardown.complete);
    stopped.cancellationBarrier = delayedTeardown;
    stopped.delta('A partial answer');
    await tester.pump();
    await tester.pump();
    expect(find.text('A partial answer'), findsOneWidget);
    expect(find.byType(AssistantAnswerExport), findsNothing);
    expect(find.byType(AssistantReadAloud), findsNothing);
    await tester.tap(_stop);
    await tester.pumpAndSettle();
    expect(stopped.cancelled, isTrue);
    expect(delayedTeardown.isCompleted, isFalse);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('A partial answer'), findsOneWidget);
    expect(find.textContaining('Response stopped'), findsOneWidget);
    expect(find.byType(AssistantAnswerExport), findsNothing);
    expect(find.byType(AssistantReadAloud), findsNothing);
    expect(_stop, findsNothing);
    expect(app.sends, hasLength(1));

    await _enter(tester, 'Keep my typed draft');
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Edit and retry'))
          .onPressed,
      isNull,
    );
    expect(_draft(tester), 'Keep my typed draft');
    await _enter(tester, '');
    await tester.tap(_edit);
    await tester.pump();
    expect(_draft(tester), 'Find my room');
    expect(app.sends, hasLength(1));

    await _submit(tester, app);
    expect(app.sends, hasLength(2));
    expect(
      app.sends.last.headers['Idempotency-Key'],
      app.sends.first.headers['Idempotency-Key'],
    );
    app.attempts.last.finish('settled', 'Find my room');
    await tester.pumpAndSettle();
    expect(find.textContaining('Response stopped'), findsNothing);
    expect(find.text('Completed answer settled'), findsOneWidget);
    expect(find.byType(AssistantAnswerExport), findsOneWidget);
    expect(find.byType(AssistantReadAloud), findsOneWidget);
  });

  testWidgets('leaving a named conversation releases only its generation', (
    tester,
  ) async {
    final app = _Harness();
    await app.mount(tester, conversationId: 'first-thread');
    await _enter(tester, 'Same prompt');
    await _submit(tester, app);
    final old = app.attempts.single;
    expect(app.sends.first.query['conversation_id'], 'first-thread');
    old.delta('Private fragment from the first thread');
    await tester.pump();
    await tester.pump();

    final context = tester.element(find.byType(AssistantScreen));
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              const AssistantScreen(conversationId: 'second-thread'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(old.cancelled, isTrue);
    expect(find.text('Private fragment from the first thread'), findsNothing);
    expect(_draft(tester), isEmpty);
    await _enter(tester, 'Same prompt');
    await _submit(tester, app);
    expect(app.sends.last.query['conversation_id'], 'second-thread');
    expect(
      app.sends.last.headers['Idempotency-Key'],
      isNot(app.sends.first.headers['Idempotency-Key']),
    );
    app.attempts.last.finish('second', 'Same prompt');
    await tester.pumpAndSettle();
    expect(find.text('Completed answer second'), findsOneWidget);
  });

  testWidgets(
    'same-route deletion keeps typed text but drops a stopped draft',
    (tester) async {
      final app = _Harness();
      await app.mount(tester);
      await _enter(tester, 'Question before deletion');
      await _submit(tester, app);
      app.attempts.single.delta('Old private fragment');
      await tester.pump();
      await tester.pump();
      await tester.tap(_stop);
      await tester.pumpAndSettle();
      expect(find.text('Old private fragment'), findsOneWidget);

      await _enter(tester, 'Keep my typed draft');
      await tester.tap(find.byTooltip('Assistant conversations'));
      await tester.pumpAndSettle();
      // The default row intentionally has no Delete. Exercise the screen's
      // defensive branch with the receipt a successful picker delete returns.
      final dialog = tester.element(find.byType(AssistantConversations));
      Navigator.of(dialog)
          .pop<AssistantConversationChoice>((id: null, deleted: true));
      await tester.pumpAndSettle();
      expect(find.text('Old private fragment'), findsNothing);
      expect(_edit, findsNothing);
      expect(_draft(tester), 'Keep my typed draft');

      await _enter(tester, 'Question before deletion');
      await _submit(tester, app);
      expect(
        app.sends.last.headers['Idempotency-Key'],
        isNot(app.sends.first.headers['Idempotency-Key']),
      );
      app.attempts.last.finish('new', 'Question before deletion');
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'editing a completed prompt submits a new exchange only on Send',
    (tester) async {
      final app = _Harness();
      await app.mount(tester);
      await _enter(tester, 'Original prompt');
      await _submit(tester, app);
      app.attempts.single.finish('original', 'Original prompt');
      await tester.pumpAndSettle();

      await tester.tap(_edit);
      await tester.pump();
      expect(_draft(tester), 'Original prompt');
      expect(app.sends, hasLength(1));
      await _enter(tester, 'New prompt');
      await _submit(tester, app);
      expect(app.sends, hasLength(2));
      expect(
        app.sends.last.headers['Idempotency-Key'],
        isNot(app.sends.first.headers['Idempotency-Key']),
      );
      expect(app.sends.last.json['text'], 'New prompt');
      expect(app.adapter.sent.every((request) => request.path == _url), isTrue);
      app.attempts.last.finish('new', 'New prompt');
      await tester.pumpAndSettle();
      expect(find.text('Completed answer original'), findsOneWidget);
      expect(find.text('Completed answer new'), findsOneWidget);
    },
  );
}

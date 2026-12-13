import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_photos.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_view.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tex_math_flutter/tex_math_flutter.dart';

import '../../helpers/fake_api.dart';
import '../listings/fixtures.dart';

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'photo_limit': 4,
};

const _exchange = {
  'id': 'exchange-1',
  'created_at': '2026-12-03T10:00:00Z',
  'prompt': 'Hello',
  'answer':
      '## Early reply\n\n'
      r'$x^2$',
  'tokens': 32,
  'listing_ids': ['listing-1'],
  'read_calls': ['Read a listing'],
};

final _card = {
  'id': 'action-1',
  'operation': 'join_listing_purchase',
  'label': 'Join this group purchase',
  'consequence': 'One unit will be held for you.',
  'target_id': 'listing-1',
  'target_label': 'Campus notebooks',
  'parameters': {'units': 1},
  'state': 'proposed',
  'expires_at': '2099-12-03T10:10:00Z',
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

  test('sends a draft using the explicit draft endpoint', () async {
    final adapter = FakeHttpAdapter();
    adapter.reply(200, {..._card, 'state': 'executed'});
    final card = AssistantActionCard.fromJson(_card);
    final result = await _api(adapter)
        .resolve(card, AssistantDecision.sendDraft, 'draft-key', CancelToken());
    expect(result.state, ActionState.executed);
    expect(adapter.sent.single.path, endsWith('/actions/action-1/send-draft'));
    expect(adapter.sent.single.headers['Idempotency-Key'], 'draft-key');
  });

  testWidgets('shows immutable parameters and confirms only on button tap', (
    tester,
  ) async {
    final api = _AssistantFixture(
      initial: AssistantExchange.fromJson({
        ..._exchange,
        'listing_ids': <String>[],
        'actions': [_card],
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [assistantApiProvider.overrideWithValue(api)],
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
    expect(find.text('Units: 1'), findsOneWidget);
    expect(find.text('One unit will be held for you.'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(api.decisions, isEmpty);
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(api.decisions, [AssistantDecision.confirm]);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
  });

  testWidgets('official reference starts an editable unsent RU draft', (
    tester,
  ) async {
    final api = _AssistantFixture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [assistantApiProvider.overrideWithValue(api)],
        child: const MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('ru'),
          home: AssistantScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final starter = find.widgetWithText(ActionChip, 'Спросить справочник');
    final field = find.byType(TextField);
    final composer = tester.widget<TextField>(field).controller!;
    await tester.enterText(field, 'Мой черновик');
    await tester.pump();
    expect(tester.widget<ActionChip>(starter).onPressed, isNull);
    await tester.enterText(field, '');
    await tester.pump();
    await tester.tap(starter);
    await tester.pump();
    expect(composer.text, 'Справка: ');
    expect(api.prompts, isEmpty);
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
              ...listingJson(),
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
    api.add(const AssistantDelta('## Early'));
    api.add(const AssistantReadCall('Read a listing'));
    api.add(const AssistantListing('listing-1'));
    await tester.pump();
    await tester.pump();
    expect(api.prompts, ['Hello']);
    expect(find.text('Early'), findsOneWidget);
    expect(find.textContaining('Read a listing'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Campus bicycle'), findsOneWidget);
    expect(find.text('Early reply'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    api.add(
      const AssistantDelta(
        ' reply\n\n'
        r'$x^2',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text(r'$x^2'), findsOneWidget);
    expect(find.byType(TexMath), findsNothing);
    api.add(const AssistantDelta(r'$'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(TexMath), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    api.finish(AssistantExchange.fromJson(_exchange));
    await tester.pumpAndSettle();
    expect(find.text('Early reply'), findsOneWidget);
    expect(find.byType(TexMath), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Campus bicycle'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
    await tester.pumpAndSettle();
    expect(api.cleared, isTrue);
    expect(find.text('Early reply'), findsNothing);
  });
  testWidgets(
    'previews and removes photos, retries upload, and sends photo alone',
    (tester) async {
      final api = _AssistantFixture();
      final photos = _FakePhotos();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assistantApiProvider.overrideWithValue(api),
            assistantPhotosProvider.overrideWithValue(photos),
            photoPickerProvider.overrideWithValue(_FakePicker()),
          ],
          child: MaterialApp(
            theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const AssistantScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final attach = find.byTooltip('Attach photo');
      await tester.tap(attach);
      await tester.pumpAndSettle();
      expect(find.text('picture.png'), findsOneWidget);
      expect(photos.attempts, isEmpty);
      await tester.tap(find.byTooltip('Remove photo'));
      await tester.pumpAndSettle();
      expect(find.text('picture.png'), findsNothing);

      await tester.tap(attach);
      await tester.pumpAndSettle();
      final send = find.byTooltip('Send message');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not upload the photos'),
        findsOneWidget,
      );
      expect(find.text('picture.png'), findsOneWidget);
      expect(api.prompts, isEmpty);
      expect(
        tester.widget<InputChip>(find.byType(InputChip)).onPressed,
        isNull,
      );

      await tester.tap(send);
      await tester.pump();
      await tester.pump();
      expect(photos.attempts.length, 2);
      expect(identical(photos.attempts.first, photos.attempts.last), isTrue);
      expect(api.prompts, ['']);
      expect(api.sentPhotoIds, [
        ['photo-1'],
      ]);
      api.finish(
        AssistantExchange.fromJson({
          ..._exchange,
          'prompt': '',
          'answer': '',
          'listing_ids': <String>[],
          'read_calls': <String>[],
          'photo_ids': ['photo-1'],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPhotoView), findsOneWidget);
      expect(find.text('picture.png'), findsNothing);
    },
  );

  testWidgets('stopping a photo prompt preserves bytes and replay key', (
    tester,
  ) async {
    final api = _AssistantFixture();
    final uploaded = Completer<void>();
    final photos = _FakePhotos(rejectFirst: false, uploadBarrier: uploaded);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantApiProvider.overrideWithValue(api),
          assistantPhotosProvider.overrideWithValue(photos),
          photoPickerProvider.overrideWithValue(_FakePicker()),
        ],
        child: MaterialApp(
          theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const AssistantScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach photo'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Photo question');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(find.byTooltip('Stop response'), findsNothing);
    expect(api.sentKeys, isEmpty);

    uploaded.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Stop response'), findsOneWidget);
    api.add(const AssistantDelta('Partial answer'));
    await tester.pump();
    await tester.tap(find.byTooltip('Stop response'));
    await tester.pumpAndSettle();
    expect(find.text('Partial answer'), findsOneWidget);
    expect(find.text('picture.png'), findsOneWidget);
    expect(api.sentCancels.single.isCancelled, isTrue);

    await tester.tap(find.text('Edit and retry'));
    await tester.pumpAndSettle();
    expect(find.text('Photo question'), findsWidgets);
    expect(api.sentKeys.length, 1);
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump();
    expect(api.sentKeys, [api.sentKeys.first, api.sentKeys.first]);
    expect(api.sentPhotoIds, [
      ['photo-1'],
      ['photo-1'],
    ]);
    expect(identical(photos.attempts.first, photos.attempts.last), isTrue);
    api.finish(
      AssistantExchange.fromJson({
        ..._exchange,
        'prompt': 'Photo question',
        'answer': 'Completed photo answer',
        'listing_ids': <String>[],
        'read_calls': <String>[],
        'photo_ids': ['photo-1'],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Completed photo answer'), findsOneWidget);
    expect(find.text('picture.png'), findsNothing);
    expect(find.text('Edit and retry'), findsNothing);
  });
}

class _FakePicker implements PhotoPicker {
  @override
  bool get hasCamera => false;

  @override
  Future<XFile?> camera() async => null;

  @override
  Future<List<XFile>> gallery({required int limit}) async => [
    XFile.fromData(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX6cAAAAASUVORK5CYII=',
      ),
      name: 'picture.png',
      path: 'picture.png',
    ),
  ];
}

class _FakePhotos implements AssistantPhotos {
  _FakePhotos({this.rejectFirst = true, this.uploadBarrier});

  final bool rejectFirst;
  final Completer<void>? uploadBarrier;
  final attempts = <AssistantPhotoDraft>[];

  @override
  Future<String> upload(AssistantPhotoDraft draft, CancelToken cancel) async {
    attempts.add(draft);
    if (rejectFirst && attempts.length == 1) {
      throw const AssistantPhotoRejected();
    }
    await uploadBarrier?.future;
    return 'photo-1';
  }

  @override
  Future<AssistantPhotoOutput> get(String id, CancelToken cancel) async {
    expect(id, 'photo-1');
    throw const NetworkFailure();
  }
}

class _AssistantFixture implements AssistantApi {
  _AssistantFixture({this.initial});

  final AssistantExchange? initial;
  final decisions = <AssistantDecision>[];
  var _updates = StreamController<AssistantUpdate>();
  final prompts = <String>[];
  final sentKeys = <String>[];
  final sentCancels = <CancelToken>[];
  final sentPhotoIds = <List<String>>[];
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
    String? conversationId,
  }) async => AssistantHistory.fromJson({
    ..._history,
    if (initial case final exchange?) 'items': [exchange.toJson()],
  });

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
  }) async {
    decisions.add(decision);
    return AssistantActionCard.fromJson({
      ...card.toJson(),
      'state': 'executed',
    });
  }

  @override
  Stream<AssistantUpdate> send(
    String text,
    String key,
    CancelToken cancel, {
    List<String> photoIds = const [],
    List<String> reusedPhotoIds = const [],
    String? conversationId,
    AssistantContextRef? context,
    String? documentExcerpt,
    QuoteLocator? quote,
  }) {
    if (prompts.isNotEmpty) {
      unawaited(_updates.close());
      _updates = StreamController<AssistantUpdate>();
    }
    prompts.add(text);
    sentKeys.add(key);
    sentCancels.add(cancel);
    sentPhotoIds.add(photoIds);
    return _updates.stream;
  }

  @override
  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) async => cleared = true;
}

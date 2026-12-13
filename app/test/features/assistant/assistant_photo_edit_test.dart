import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_image.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/assistant/data/assistant_photo_raster.dart';
import 'package:campus/src/features/assistant/data/assistant_photos.dart';
import 'package:campus/src/features/assistant/presentation/assistant_conversations.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_draft_thumbnail.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_editor.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_view.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import 'assistant_photo_fixture.dart';

const _metadata = 'SYNTHETIC-PRIVATE-PHOTO-METADATA';
const _editConfig = PhotoConfig(
  maxBytes: 1024 * 1024,
  listingLimit: 3,
  pollInterval: Duration.zero,
  processingTimeout: Duration(seconds: 1),
);

Future<ui.Image> _decodePixels(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<ByteData> _rgba(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;

int _pixel(ByteData bytes, int width, int x, int y) =>
    bytes.getUint32((y * width + x) * 4);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'rotate, crop, and fully overwrite fractional mask boundaries',
    () async {
      final sourceBytes = assistantPhotoWithExif();
      expect(latin1.decode(sourceBytes), contains(_metadata));
      final source = await decodeAssistantPhoto(sourceBytes, _editConfig);
      final rotated = await transformAssistantPhoto(
        source,
        AssistantPhotoOperation.rotateRight,
      );
      final cropped = await transformAssistantPhoto(
        rotated,
        AssistantPhotoOperation.crop,
        selection: const Rect.fromLTRB(0, 0.125, 1, 0.875),
      );
      final masked = await transformAssistantPhoto(
        cropped,
        AssistantPhotoOperation.redact,
        selection: const Rect.fromLTRB(0.32, 0.34, 0.62, 0.64),
      );
      addTearDown(() {
        source.dispose();
        rotated.dispose();
        cropped.dispose();
        masked.dispose();
      });
      expect((rotated.width, rotated.height), (6, 8));
      expect((cropped.width, cropped.height), (6, 6));
      final png = await encodeAssistantPhoto(masked, _editConfig.maxBytes);
      expect(latin1.decode(png), isNot(contains(_metadata)));
      expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final decoded = await _decodePixels(png);
      addTearDown(decoded.dispose);
      final rgba = await _rgba(decoded);
      final before = await _rgba(cropped);
      for (var y = 0; y < 6; y++) {
        for (var x = 0; x < 6; x++) {
          expect(
            _pixel(rgba, 6, x, y),
            x >= 1 && x < 4 && y >= 2 && y < 4
                ? 0x000000ff
                : _pixel(before, 6, x, y),
          );
        }
      }
      await expectLater(
        encodeAssistantPhoto(masked, 8),
        throwsA(isA<AssistantPhotoEditFailure>()),
      );
    },
  );

  test(
    'crop includes only the pixels fully inside the snapped outline',
    () async {
      final source = await decodeAssistantPhoto(
        assistantPhotoWithExif(),
        _editConfig,
      );
      addTearDown(source.dispose);
      const selection = Rect.fromLTRB(0.12501, 0.16668, 0.87499, 0.83332);
      expect(
        assistantPhotoSelectionPixels(source, selection, crop: true),
        const Rect.fromLTRB(2, 2, 6, 4),
      );
      final crop = await transformAssistantPhoto(
        source,
        AssistantPhotoOperation.crop,
        selection: selection,
      );
      addTearDown(crop.dispose);
      expect((crop.width, crop.height), (4, 2));
      final result = await _rgba(crop);
      final original = await _rgba(source);
      for (var y = 0; y < crop.height; y++) {
        for (var x = 0; x < crop.width; x++) {
          expect(
            _pixel(result, crop.width, x, y),
            _pixel(original, source.width, x + 2, y + 2),
          );
        }
      }
      await expectLater(
        transformAssistantPhoto(
          source,
          AssistantPhotoOperation.crop,
          selection: const Rect.fromLTRB(0.13, 0.17, 0.2, 0.23),
        ),
        throwsA(isA<AssistantPhotoEditFailure>()),
      );
    },
  );

  test('enforces the shared source byte and pixel budgets', () async {
    final source = assistantPhotoWithExif();
    for (final config in [
      const PhotoConfig(
        maxBytes: 1024 * 1024,
        maxPixels: 47,
        listingLimit: 3,
        pollInterval: Duration.zero,
        processingTimeout: Duration(seconds: 1),
      ),
      const PhotoConfig(
        maxBytes: 8,
        listingLimit: 3,
        pollInterval: Duration.zero,
        processingTimeout: Duration(seconds: 1),
      ),
    ]) {
      expect(canDecodeAssistantPhoto(source, config), isFalse);
      await expectLater(
        decodeAssistantPhoto(source, config),
        throwsA(isA<AssistantPhotoEditFailure>()),
      );
    }
  });

  testWidgets('an unpreviewable photo can be attached but not edited', (
    tester,
  ) async {
    final api = FakeHttpAdapter()
      ..reply(200, {
        'items': <Object?>[],
        'next_page': null,
        'photo_limit': 3,
        'provider_consent_required': false,
        'message_max_chars': 2000,
      });
    final uploader = _UploadProbe();
    final dio = Dio()..httpClientAdapter = api;
    addTearDown(() => dio.close(force: true));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          campusApiProvider.overrideWithValue(CampusApi(dio)),
          assistantPhotosProvider.overrideWithValue(uploader),
          photoConfigProvider.overrideWithValue(
            const PhotoConfig(
              maxBytes: 1024 * 1024,
              maxPixels: 47, // The synthetic JPEG has 48 pixels.
              listingLimit: 3,
              pollInterval: Duration.zero,
              processingTimeout: Duration(seconds: 1),
            ),
          ),
          photoPickerProvider.overrideWithValue(_Picker()),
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

    final chip = tester.widget<InputChip>(find.byType(InputChip));
    expect(chip.avatar, isA<PhotoPlaceholder>());
    expect(chip.onPressed, isNull);
    expect(find.byTooltip('Edit photo'), findsNothing);
    expect(uploader.attempts, isEmpty);
    expect(api.sent.where((call) => call.method == 'POST'), isEmpty);

    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(uploader.attempts.single.bytes, assistantPhotoWithExif());
    expect(uploader.attempts.single.previewAllowed, isFalse);
    expect(uploader.attempts.single.canEdit, isFalse);
  });

  testWidgets('repeated rejected file requires replacement', (tester) async {
    final api = FakeHttpAdapter();
    final storage = await _attachPhoto(tester, api);
    api
      ..reply(201, _form)
      ..reply(202, _file('rejected'));
    final send = find.byTooltip('Send message');
    await tester.tap(send);
    await tester.pumpAndSettle();
    // The adapter keeps returning the same live rejection on further GETs.
    final count = api.sent.length;
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(count));
    expect(find.byIcon(Icons.error_outline), findsWidgets);
    expect(storage.sent, hasLength(1));
    expect(find.textContaining('choose another photo'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove photo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('choose another photo'), findsNothing);
    expect(find.text('Unsent text'), findsOneWidget);
    await tester.tap(find.byTooltip('Attach photo'));
    await tester.pumpAndSettle();
    api
      ..reply(201, {..._form, 'file_id': 'photo-2'})
      ..reply(202, {..._file('rejected'), 'id': 'photo-2'});
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(storage.sent, hasLength(2));
    expect(api.sent.last.path, contains('photo-2'));
    expect(find.textContaining('choose another photo'), findsOneWidget);
  });

  testWidgets('photo replacement and removal bind the interrupted retry', (
    tester,
  ) async {
    const thread = 'planning';
    const prompt = 'Unsent text';
    const photo = 'photo-2';
    const messages = '/api/v1/me/assistant/messages';
    final api = FakeHttpAdapter();
    final storage = await _attachPhoto(tester, api, conversationId: thread);
    final send = find.byTooltip('Send message');
    final stop = find.widgetWithIcon(IconButton, Icons.stop);
    final edit = find.text('Edit and retry');
    List<SentRequest> sends() => api.sent
        .where((call) => call.method == 'POST' && call.path == messages)
        .toList();

    Future<void> waitForAttempt(int count) async {
      for (var i = 0; i < 25 && sends().length < count; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(sends(), hasLength(count));
      await tester.pump();
    }

    api
      ..reply(201, _form)
      ..reply(202, _file('rejected'));
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sends(), isEmpty);
    expect(storage.sent, hasLength(1));
    expect(find.textContaining('choose another photo'), findsOneWidget);
    final beforeBlockedTap = api.sent.length;
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(beforeBlockedTap));
    await tester.tap(find.byTooltip('Remove photo'));
    await tester.pumpAndSettle();
    expect(find.text(prompt), findsOneWidget);

    await tester.tap(find.byTooltip('Attach photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('source-with-private-name.jpg'));
    await _waitForRaster(tester, (image) => image.width == 8);
    await tester.tap(find.text('Rotate right'));
    await _waitForRaster(tester, (image) => image.width == 6);
    await tester.tap(find.text('Use edited photo'));
    await _pumpUntil(
      tester,
      () => find.text('assistant-photo.png').evaluate().isNotEmpty,
    );
    expect(storage.sent, hasLength(1));
    expect(sends(), isEmpty);

    Map<String, Object?> exchange(String id, String answer) => {
      'id': id,
      'created_at': '2026-12-03T10:00:00Z',
      'prompt': prompt,
      'answer': answer,
      'tokens': 12,
      'listing_ids': <String>[],
      'read_calls': <String>[],
    };
    final ready = {..._file('ready'), 'id': photo};
    final first = StreamController<Uint8List>();
    final second = StreamController<Uint8List>();
    addTearDown(() {
      if (!first.isClosed) unawaited(first.close());
      if (!second.isClosed) unawaited(second.close());
    });
    final eventHeaders = {
      Headers.contentTypeHeader: ['text/event-stream'],
    };
    api
      ..reply(201, {..._form, 'file_id': photo})
      ..reply(202, ready)
      ..route((_) => ResponseBody(first.stream, 200, headers: eventHeaders));
    await tester.tap(send);
    await waitForAttempt(1);
    final original = sends().single;
    expect(original.json['photo_ids'], [photo]);
    expect(original.query['conversation_id'], thread);
    final key = original.headers['Idempotency-Key'];
    expect(key, isNotEmpty);
    final upload = storage.sent.last.data! as FormData;
    expect(upload.files.single.value.filename, 'assistant-photo.png');
    expect(storage.sent, hasLength(2));
    first.add(utf8.encode('event: delta\ndata: {"text":"Partial"}\n\n'));
    await tester.pump();
    await tester.tap(stop);
    await tester.pumpAndSettle();

    api.reply(200, {
      'items': [exchange('other-tab', 'Partial from another tab')],
      'next_page': null,
      'photo_limit': 3,
      'provider_consent_required': false,
      'message_max_chars': 2000,
      'conversation_id': thread,
    });
    unawaited(
      tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show(),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pump();
    api
      ..reply(200, ready)
      ..route((_) => ResponseBody(second.stream, 200, headers: eventHeaders));
    await tester.tap(send);
    await waitForAttempt(2);
    final retry = sends().last;
    expect(retry.json, original.json);
    expect(retry.query, original.query);
    expect(retry.headers['Idempotency-Key'], key);
    expect(storage.sent, hasLength(2));
    first.add(
      utf8.encode(
        'event: done\ndata: ${jsonEncode({'exchange': exchange('stale', 'Stale receipt')})}\n\n',
      ),
    );
    await tester.pump();
    expect(find.text('Stale receipt'), findsNothing);

    await tester.tap(stop);
    await tester.pumpAndSettle();
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pump();
    await tester.tap(find.byTooltip('Remove photo'));
    await tester.pumpAndSettle();
    api.route(
      (_) => ResponseBody.fromString(
        'event: done\ndata: ${jsonEncode({'exchange': exchange('final', 'Final text reply')})}\n\n',
        200,
        headers: eventHeaders,
      ),
    );
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sends(), hasLength(3));
    final changed = sends().last;
    expect(changed.json['text'], prompt);
    expect(changed.json.containsKey('photo_ids'), isFalse);
    expect(changed.headers['Idempotency-Key'], isNot(key));
    expect(changed.query['conversation_id'], thread);
    expect(storage.sent, hasLength(2));
    expect(find.text('Final text reply'), findsOneWidget);
    expect(find.text('Stale receipt'), findsNothing);
  });

  testWidgets('temporary failure resumes the same upload before rejection', (
    tester,
  ) async {
    final api = FakeHttpAdapter();
    final storage = await _attachPhoto(tester, api);
    api
      ..reply(201, _form)
      ..reply(503, {'title': 'Unavailable'})
      ..reply(200, _file('rejected'));
    final send = find.byTooltip('Send message');
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.textContaining('Try sending again'), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(api.sent.last.method, 'GET');
    expect(api.sent.last.path, contains('photo-1'));
    expect(storage.sent, hasLength(1));
    expect(find.textContaining('choose another photo'), findsOneWidget);
  });

  testWidgets('cancel during PNG encoding keeps the chat and original draft', (
    tester,
  ) async {
    final encoded = Completer<Uint8List>();
    late ui.Image edited;
    await _attachPhoto(
      tester,
      FakeHttpAdapter(),
      encode: (image, limit) {
        edited = image;
        return encoded.future;
      },
    );
    await tester.tap(find.text('source-with-private-name.jpg'));
    await _waitForRaster(tester, (image) => image.width == 8);
    await tester.tap(find.text('Rotate right'));
    await _waitForRaster(tester, (image) => image.width == 6);
    await tester.tap(find.text('Use edited photo'));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    final editor = tester.element(
      find.byType(AssistantPhotoEditor, skipOffstage: false),
    );
    expect(ModalRoute.of(editor)!.animation!.status, AnimationStatus.reverse);
    final png = await tester.runAsync(
      () => encodeAssistantPhoto(edited, _editConfig.maxBytes),
    );
    encoded.complete(png!);
    await tester.pump();
    expect(editor.mounted, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantScreen), findsOneWidget);
    expect(find.text('Unsent text'), findsOneWidget);
    expect(
      tester
          .widget<AssistantPhotoDraftThumbnail>(
            find.byType(AssistantPhotoDraftThumbnail),
          )
          .bytes,
      assistantPhotoWithExif(),
    );
  });

  testWidgets('landscape crop keeps selection and controls reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ru'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: ProviderScope(
          child: AssistantPhotoEditor(
            source: assistantPhotoWithExif(),
            config: _editConfig,
          ),
        ),
      ),
    );
    await _waitForRaster(tester, (image) => image.width == 8);
    final preview = find.byKey(const ValueKey('assistant-photo-edit-preview'));
    for (final label in ['Снять выделение', 'Применить выделение']) {
      final crop = find.text('Обрезать');
      await tester.ensureVisible(crop);
      await tester.pumpAndSettle();
      await tester.tap(crop);
      await tester.pumpAndSettle();
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      final rect = tester.getRect(preview);
      final start = rect.topLeft + const Offset(12, 10);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(2, 24));
      await tester.pump();
      await drag.moveBy(const Offset(72, 55));
      await drag.up();
      await tester.pumpAndSettle();
      final action = find.text(label);
      // Swipe beside the photo, as a user would, without moving the selection.
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      await tester.dragFrom(
        Offset(viewport.left + 12, viewport.bottom - 10),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      if (label == 'Снять выделение') {
        await tester.pumpAndSettle();
      } else {
        await _waitForRaster(tester, (image) => image.width < 8);
      }
    }
  });

  testWidgets(
    'preview and undo are local; storage gets only the final edited PNG',
    (tester) async {
      final api = FakeHttpAdapter();
      final storage = await _attachPhoto(tester, api, text: '');
      api
        ..reply(201, _form)
        ..reply(202, _file('ready'))
        ..route(
          (_) => ResponseBody.fromString(
            'event: done\ndata: ${jsonEncode({
              'exchange': {
                'id': 'exchange-1',
                'created_at': '2026-12-03T10:00:00Z',
                'prompt': '',
                'answer': 'Photo received',
                'tokens': 12,
                'listing_ids': <String>[],
                'read_calls': <String>[],
                'photo_ids': ['photo-1'],
              },
            })}\n\n',
            200,
            headers: {
              Headers.contentTypeHeader: ['text/event-stream'],
            },
          ),
        )
        ..reply(404, {'title': 'Preview unavailable in this test'});
      await tester.tap(find.text('source-with-private-name.jpg'));
      await _waitForRaster(tester, (image) => image.width == 8);
      expect(api.sent.where((call) => call.method == 'POST'), isEmpty);
      expect(storage.sent, isEmpty);

      await tester.tap(find.text('Rotate right'));
      await _waitForRaster(tester, (image) => image.width == 6);
      await tester.tap(find.text('Undo'));
      await _waitForRaster(tester, (image) => image.width == 8);
      await tester.tap(find.text('Hide details'));
      await tester.pumpAndSettle();
      final preview = find.byKey(
        const ValueKey('assistant-photo-edit-preview'),
      );
      final rect = tester.getRect(preview);
      final start =
          rect.topLeft + Offset(rect.width * 0.22, rect.height * 0.24);
      final drag = await tester.startGesture(start);
      await drag.moveBy(Offset(rect.width * 0.17, rect.height * 0.175));
      await tester.pump();
      await drag.moveBy(Offset(rect.width * 0.17, rect.height * 0.175));
      await drag.up();
      await tester.pumpAndSettle();
      final apply = find.widgetWithText(OutlinedButton, 'Apply selection');
      expect(tester.widget<OutlinedButton>(apply).onPressed, isNotNull);
      await tester.tap(apply);
      final use = find.widgetWithText(FilledButton, 'Use edited photo');
      await _pumpUntil(
        tester,
        () => tester.widget<FilledButton>(use).onPressed != null,
      );
      await tester.tap(use);
      await _pumpUntil(
        tester,
        () => find.text('assistant-photo.png').evaluate().isNotEmpty,
      );
      expect(find.text('source-with-private-name.jpg'), findsNothing);
      expect(storage.sent, isEmpty);
      expect(api.sent.where((call) => call.method == 'POST'), isEmpty);

      final chip = tester.widget<InputChip>(find.byType(InputChip));
      final savedBytes = (chip.avatar! as AssistantPhotoDraftThumbnail).bytes;
      await tester.tap(find.byTooltip('Send message'));
      await _pumpUntil(
        tester,
        () =>
            find.byType(AssistantPhotoView).evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );

      final upload = storage.sent.single.data! as FormData;
      expect(upload.files.single.key, 'file');
      final part = upload.files.single.value;
      expect(part.filename, 'assistant-photo.png');
      final uploaded = await part.clone().finalize().fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      expect(uploaded, savedBytes);
      expect(latin1.decode(uploaded), isNot(contains(_metadata)));
      final image = await tester.runAsync(
        () => _decodePixels(Uint8List.fromList(uploaded)),
      );
      expect(image, isNotNull);
      final rgba = await tester.runAsync(() => _rgba(image!));
      expect(_pixel(rgba!, 8, 2, 2), 0x000000ff);
      expect(_pixel(rgba, 8, 7, 5), isNot(0x000000ff));
      image!.dispose();
      final message = api.sent.singleWhere(
        (request) =>
            request.method == 'POST' &&
            request.path.endsWith('/assistant/messages'),
      );
      expect(message.json['photo_ids'], ['photo-1']);
      expect(find.byType(AssistantPhotoView), findsOneWidget);
    },
  );

  for (final scenario in ['default reset', 'Clear', 'named deletion']) {
    testWidgets('$scenario drops the edited photo without sending it', (
      tester,
    ) async {
      const namedId = 'named-thread';
      const defaultId = 'default-thread';
      final named = scenario == 'named deletion';
      final id = named ? namedId : null;
      Map<String, Object?> history(String threadId) => {
        'items': <Object?>[],
        'next_page': null,
        'photo_limit': 3,
        'provider_consent_required': false,
        'message_max_chars': 2000,
        'conversation_id': threadId,
        'conversation_title': threadId == namedId ? 'Planning' : null,
      };
      final api = FakeHttpAdapter()..reply(200, history(id ?? defaultId));
      if (scenario == 'Clear') {
        api.reply(204, null);
      } else {
        api.reply(200, {
          'items': [
            {
              'id': defaultId,
              'title': null,
              'created_at': '2026-12-12T00:00:00Z',
              'is_default': true,
            },
            if (named)
              {
                'id': namedId,
                'title': 'Planning',
                'created_at': '2026-12-12T00:00:00Z',
                'is_default': false,
              },
          ],
          'next_page': null,
        });
        if (named) api.reply(204, null);
        api.reply(200, history(defaultId));
      }
      final uploader = _UploadProbe();
      final dio = Dio()..httpClientAdapter = api;
      final router = GoRouter(
        initialLocation: AppRoutes.assistantFor(id),
        routes: [
          GoRoute(
            path: AppRoutes.assistant,
            builder: (context, state) {
              final thread = state.uri.queryParameters['conversation'];
              return AssistantScreen(
                key: ValueKey(thread),
                conversationId: thread,
              );
            },
          ),
        ],
      );
      addTearDown(() {
        router.dispose();
        dio.close(force: true);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            campusApiProvider.overrideWithValue(CampusApi(dio)),
            assistantPhotosProvider.overrideWithValue(uploader),
            photoConfigProvider.overrideWithValue(_editConfig),
            photoPickerProvider.overrideWithValue(_Picker()),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'Unsent text');
      await tester.tap(find.byTooltip('Attach photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('source-with-private-name.jpg'));
      await _waitForRaster(tester, (image) => image.width == 8);
      await tester.tap(find.text('Rotate right'));
      await _waitForRaster(tester, (image) => image.width == 6);
      await tester.tap(find.widgetWithText(FilledButton, 'Use edited photo'));
      await _pumpUntil(
        tester,
        () => find.text('assistant-photo.png').evaluate().isNotEmpty,
      );

      if (scenario == 'Clear') {
        await tester.tap(find.byTooltip('Clear history'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
      } else {
        await tester.tap(find.byTooltip('Assistant conversations'));
        await tester.pumpAndSettle();
        if (named) {
          await tester.tap(find.byTooltip('Delete conversation'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, 'Delete conversation'),
          );
        } else {
          expect(find.byTooltip('Delete conversation'), findsNothing);
          // The default row has no Delete control; inject the typed result.
          Navigator.of(tester.element(find.byType(AssistantConversations)))
              .pop<AssistantConversationChoice>((id: null, deleted: true));
        }
      }
      await tester.pumpAndSettle();

      expect(find.byType(InputChip), findsNothing);
      expect(find.text('assistant-photo.png'), findsNothing);
      expect(
        find.byKey(const ValueKey('assistant-photo-edit-preview')),
        findsNothing,
      );
      expect(find.text('Unsent text'), named ? findsNothing : findsOneWidget);
      expect(uploader.attempts, isEmpty);
      expect(api.sent.where((request) => request.method == 'POST'), isEmpty);
      expect(
        api.sent.where((request) => request.method == 'DELETE').length,
        scenario == 'default reset' ? 0 : 1,
      );
    });
  }
}

Future<void> _waitForRaster(
  WidgetTester tester,
  bool Function(ui.Image) predicate,
) => _pumpUntil(tester, () {
  final preview = find.descendant(
    of: find.byKey(const ValueKey('assistant-photo-edit-preview')),
    matching: find.byType(RawImage),
  );
  return preview.evaluate().isNotEmpty &&
      predicate(tester.widget<RawImage>(preview).image!);
});

Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    if (done()) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('Timed out waiting for the local photo editor');
}

const _form = {
  'file_id': 'photo-1',
  'url': 'https://storage.test/signed',
  'fields': {'key': 'photos/photo-1'},
  'expires_at': '2099-02-01T00:00:00Z',
};

Map<String, Object?> _file(String status) => {
  'id': 'photo-1',
  'purpose': 'assistant_photo',
  'status': status,
  'size': 64,
  'rejection_reason': status == 'rejected' ? 'invalid_image' : null,
  'expires_at': '2099-02-01T00:00:00Z',
};

Future<FakeHttpAdapter> _attachPhoto(
  WidgetTester tester,
  FakeHttpAdapter api, {
  String text = 'Unsent text',
  String? conversationId,
  Future<Uint8List> Function(ui.Image, int)? encode,
}) async {
  api.reply(200, {
    'items': <Object?>[],
    'conversation_id': conversationId,
    'next_page': null,
    'photo_limit': 3,
    'provider_consent_required': false,
    'message_max_chars': 2000,
  });
  final storage = FakeHttpAdapter()..reply(204, null);
  final dio = Dio()..httpClientAdapter = api;
  final storageDio = Dio()..httpClientAdapter = storage;
  addTearDown(() {
    dio.close(force: true);
    storageDio.close(force: true);
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        campusApiProvider.overrideWithValue(CampusApi(dio)),
        storageDioProvider.overrideWithValue(storageDio),
        if (encode != null)
          assistantPhotoEncoderProvider.overrideWithValue(encode),
        photoConfigProvider.overrideWithValue(_editConfig),
        photoPickerProvider.overrideWithValue(_Picker()),
      ],
      child: MaterialApp(
        theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        routes: {
          '/': (_) => const SizedBox(),
          '/chat': (_) => AssistantScreen(conversationId: conversationId),
        },
        initialRoute: '/chat',
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (text.isNotEmpty) await tester.enterText(find.byType(EditableText), text);
  await tester.tap(find.byTooltip('Attach photo'));
  await tester.pumpAndSettle();
  return storage;
}

class _Picker implements PhotoPicker {
  @override
  bool get hasCamera => false;

  @override
  Future<XFile?> camera() async => null;

  @override
  Future<List<XFile>> gallery({required int limit}) async => [
    XFile.fromData(
      assistantPhotoWithExif(),
      name: 'source-with-private-name.jpg',
      path: 'source-with-private-name.jpg',
    ),
  ];
}

class _UploadProbe implements AssistantPhotos {
  final attempts = <AssistantPhotoDraft>[];

  @override
  Future<String> upload(AssistantPhotoDraft draft, CancelToken cancel) async {
    attempts.add(draft);
    throw const AssistantPhotoRejected();
  }

  @override
  Future<AssistantPhotoOutput> get(String id, CancelToken cancel) async =>
      throw UnimplementedError();
}

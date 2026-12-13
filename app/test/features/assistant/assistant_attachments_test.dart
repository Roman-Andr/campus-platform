import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_attachments_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'photo_limit': 4,
  'conversation_id': 'owned-thread',
  'conversation_title': 'Planning',
};

const _library = {
  'items': [
    {'id': 'photo-1', 'created_at': '2026-12-12T10:00:00Z'},
  ],
  'next_page': null,
};

const _signedPhoto = {
  'url': 'https://storage.invalid/private-photo',
  'preview_url': 'https://storage.invalid/private-preview',
  'expires_at': '2026-12-12T10:01:00Z',
};

const _exchange = {
  'id': 'result',
  'created_at': '2026-12-12T10:00:00Z',
  'prompt': 'Edited text',
  'answer': 'Synthetic response',
  'tokens': 0,
  'listing_ids': <String>[],
  'read_calls': <String>[],
};

void main() {
  test('scoped reuse is serialized separately from uploads', () async {
    final adapter = FakeHttpAdapter();
    adapter.route(
      (_) => ResponseBody(
        Stream<Uint8List>.value(
          utf8.encode(
            'event: done\ndata: ${jsonEncode({'exchange': _exchange})}\n\n',
          ),
        ),
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream'],
        },
      ),
    );
    final dio = Dio()..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final api = AssistantApi(CampusApi(dio).assistant);
    final response = await api
        .send(
          'Edited text',
          'intent-key',
          CancelToken(),
          reusedPhotoIds: const ['photo-1'],
          conversationId: 'owned-thread',
        )
        .toList();
    expect(response.single, isA<AssistantDone>());
    final sent = adapter.sent.single;
    expect(sent.method, 'POST');
    expect(sent.query['conversation_id'], 'owned-thread');
    expect(sent.json['text'], 'Edited text');
    expect(sent.json['reused_photo_ids'], ['photo-1']);
    expect(sent.json['photo_ids'], isNull);
  });

  testWidgets('adds a scoped photo to the editable draft without sending', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter();
    adapter.reply(200, _history);
    adapter.reply(200, _library);
    adapter.reply(200, _signedPhoto);
    final draft = await _mount(tester, adapter);
    await tester.enterText(find.byType(TextField), 'Existing text');
    await tester.tap(find.byTooltip('Photos in this conversation'));
    await tester.pumpAndSettle();
    expect(adapter.sent[1].query['conversation_id'], 'owned-thread');

    await tester.tap(find.byTooltip('Attach to draft'));
    await tester.pumpAndSettle();
    expect(adapter.sent.map((request) => request.method), [
      'GET',
      'GET',
      'GET',
    ]);
    expect(adapter.sent[2].query['conversation_id'], 'owned-thread');
    expect(adapter.sent[2].path, endsWith('/photos/photo-1'));
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.text('Existing text'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Edited text');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(draft.sentPrompt, 'Edited text');
    expect(draft.sentConversation, 'owned-thread');
    expect(draft.sentReuse, ['photo-1']);
    expect(draft.sentUploads, isEmpty);
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('account rotation removes the scoped photo dialog', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history)
      ..reply(200, _library);
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    final owner = _PhotoOwner();
    await _mount(tester, adapter, storage: storage, owner: owner);
    await tester.tap(find.byTooltip('Photos in this conversation'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await storage.write(const AuthToken(accessToken: 'other-account'));
    owner.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(InputChip), findsNothing);
    expect(adapter.sent.map((request) => request.method), ['GET', 'GET']);
  });

  testWidgets('only successful Clear drops a scoped attachment', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history)
      ..reply(200, _library)
      ..reply(200, _signedPhoto)
      ..replyProblem(503, 'ai-unavailable')
      ..reply(204);
    await _mount(tester, adapter);
    await tester.tap(find.byTooltip('Photos in this conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach to draft'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    for (final remains in [true, false]) {
      await tester.tap(find.byTooltip('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), remains ? findsOneWidget : findsNothing);
    }
    expect(adapter.sent.where((r) => r.method == 'DELETE'), hasLength(2));
  });

  testWidgets('a revoked original disappears without adding or sending it', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter();
    adapter.reply(200, _history);
    adapter.reply(200, _library);
    adapter.reply(404, {
      'type': 'https://campus.test/problem/not-found',
      'title': 'Not found',
      'status': 404,
      'code': 'not_found',
    });
    await _mount(tester, adapter);

    await tester.tap(find.byTooltip('Photos in this conversation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Attach to draft'));
    await tester.pumpAndSettle();
    expect(
      find.text('There are no saved photos in this conversation.'),
      findsOneWidget,
    );
    expect(find.byType(InputChip), findsNothing);
    expect(adapter.sent.every((request) => request.method == 'GET'), isTrue);
  });
}

class _PhotoOwner extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;

  void signOut() =>
      state = const AsyncData(AuthenticationStatus.unauthenticated);
}

Future<_DraftFixture> _mount(
  WidgetTester tester,
  FakeHttpAdapter adapter, {
  AuthStorage? storage,
  _PhotoOwner? owner,
}) async {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  final client = CampusApi(dio).assistant;
  final draft = _DraftFixture(client);
  final auth = owner ?? _PhotoOwner();
  final authStorage = storage ?? AuthStorage(campusSecureStorage, isWeb: true);
  await authStorage.write(const AuthToken(accessToken: 'retained-photo-owner'));
  final container = ProviderContainer.test(
    overrides: [
      authStorageProvider.overrideWithValue(authStorage),
      authStatusProvider.overrideWith(() => auth),
      assistantApiProvider.overrideWithValue(draft),
      assistantAttachmentsApiProvider.overrideWithValue(
        AssistantAttachmentsApi(client),
      ),
      networkStatusProvider.overrideWithValue(true),
    ],
  );
  await container.read(authStatusProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: const AssistantScreen(conversationId: 'owned-thread'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return draft;
}

class _DraftFixture extends AssistantApi {
  _DraftFixture(super.client);

  String? sentPrompt;
  String? sentConversation;
  List<String>? sentReuse;
  List<String>? sentUploads;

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
  }) async* {
    sentPrompt = text;
    sentConversation = conversationId;
    sentReuse = reusedPhotoIds;
    sentUploads = photoIds;
    yield AssistantDone(AssistantExchange.fromJson(_exchange));
  }
}

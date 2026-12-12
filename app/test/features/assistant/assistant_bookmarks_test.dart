import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_bookmarks_api.dart';
import 'package:campus/src/features/assistant/data/assistant_pins_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_bookmarks.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

Map<String, Object?> _row(String id, {String? label}) => {
  'id': id,
  'turn_id': 'turn-$id',
  'conversation_id': 'thread-$id',
  'part': 'answer',
  'label': label,
  'created_at': '2026-12-12T18:00:00Z',
};

class _TestStatus extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;

  void signOut() =>
      state = const AsyncData(AuthenticationStatus.unauthenticated);
}

Future<void> _show(
  WidgetTester tester,
  FakeHttpAdapter adapter,
  Widget home, {
  AuthStorage? storage,
  _TestStatus? auth,
  bool authenticated = true,
}) async {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  final client = CampusApi(dio).assistant;
  final localStorage = storage ?? AuthStorage(campusSecureStorage, isWeb: true);
  if (authenticated && localStorage.current == null) {
    await localStorage.write(
      const AuthToken(accessToken: 'test-bookmark-owner'),
    );
  }
  final localAuth = auth ?? _TestStatus();
  final container = ProviderContainer.test(
    overrides: [
      authStorageProvider.overrideWithValue(localStorage),
      authStatusProvider.overrideWith(() => localAuth),
      assistantApiProvider.overrideWithValue(AssistantApi(client)),
      assistantPinsApiProvider.overrideWithValue(AssistantPinsApi(client)),
      networkStatusProvider.overrideWithValue(true),
      assistantBookmarksApiProvider.overrideWithValue(
        AssistantBookmarksApi(client),
      ),
    ],
  );
  await container.read(authStatusProvider.future);
  if (!authenticated) localAuth.signOut();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('signed-out Saved reads nothing', (tester) async {
    final adapter = FakeHttpAdapter();
    await _show(
      tester,
      adapter,
      AssistantBookmarksScreen(onOpen: (_) async {}),
      authenticated: false,
    );
    expect(adapter.sent, isEmpty);
  });

  testWidgets('account switch hides saved labels and dismisses rename', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'items': [_row('first', label: 'Private name')],
        'next_page': null,
      });
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    await storage.write(const AuthToken(accessToken: 'bookmark-owner-a'));
    final auth = _TestStatus();
    await _show(
      tester,
      adapter,
      AssistantBookmarksScreen(onOpen: (_) async {}),
      storage: storage,
      auth: auth,
    );
    expect(find.text('Private name'), findsOneWidget);
    await tester.tap(find.byTooltip('Rename bookmark'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await storage.write(const AuthToken(accessToken: 'bookmark-owner-b'));
    auth.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Private name'), findsNothing);
    expect(adapter.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('rename cannot open under a successor account', (tester) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'items': [_row('first', label: 'Previous account label')],
        'next_page': null,
      });
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    await storage.write(const AuthToken(accessToken: 'bookmark-owner-a'));
    final auth = _TestStatus();
    await _show(
      tester,
      adapter,
      AssistantBookmarksScreen(onOpen: (_) async {}),
      storage: storage,
      auth: auth,
    );
    expect(find.text('Previous account label'), findsOneWidget);
    await tester.tap(find.byTooltip('Rename bookmark'));
    // Rotate after opening, before the dialog has built its first frame.
    await storage.write(const AuthToken(accessToken: 'bookmark-owner-b'));
    auth.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Previous account label'), findsNothing);
    expect(adapter.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('pages, opens exact origin, renames, and removes only pointer', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'items': [_row('first', label: 'Important')],
        'next_page': 'older',
      })
      ..reply(200, {
        'items': [_row('second')],
        'next_page': null,
      })
      ..reply(200, _row('first', label: 'Updated'))
      ..reply(204);
    AssistantBookmarkOutput? opened;
    await _show(
      tester,
      adapter,
      AssistantBookmarksScreen(
        onOpen: (v) {
          opened = v;
          return Completer<void>().future;
        },
      ),
    );
    await tester.tap(find.text('Important'));
    expect(opened?.conversationId, 'thread-first');
    expect(opened?.turnId, 'turn-first');
    expect(opened?.part, AssistantBookmarkPart.answer);
    await tester.tap(find.text('Earlier bookmarks'));
    await tester.pumpAndSettle();
    expect(adapter.sent[1].query['cursor'], 'older');
    expect(find.text('Assistant reply'), findsOneWidget);
    final first = find.byKey(const ValueKey('first'));
    await tester.tap(
      find.descendant(of: first, matching: find.byTooltip('Rename bookmark')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Updated');
    await tester.tap(find.widgetWithText(FilledButton, 'Bookmark message'));
    await tester.pumpAndSettle();
    expect(find.text('Updated'), findsOneWidget);
    expect(adapter.sent[2].method, 'PUT');
    expect(adapter.sent[2].data.toString(), contains('Updated'));
    await tester.tap(
      find.descendant(of: first, matching: find.byTooltip('Remove bookmark')),
    );
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    expect(find.text('Assistant reply'), findsOneWidget);
    expect(adapter.sent[3].method, 'DELETE');
    expect(adapter.sent[3].path, endsWith('/bookmarks/turn-first/answer'));
  });
  testWidgets('opens an owned history anchor and handles vanished source', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..replyProblem(404, 'not-found')
      ..reply(200, {
        'items': <Object?>[],
        'next_page': null,
        'provider_consent_required': false,
        'message_max_chars': 2000,
        'conversation_id': 'thread-first',
      });
    await _show(
      tester,
      adapter,
      const AssistantScreen(
        conversationId: 'thread-first',
        initialOrigin: (
          turnId: 'turn-first',
          part: AssistantMessagePart.answer,
        ),
      ),
    );
    expect(adapter.sent.first.query['conversation_id'], 'thread-first');
    expect(adapter.sent.first.query['anchor'], 'turn-first');
    expect(
      find.text('This saved message is no longer available.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Show latest messages'));
    await tester.pumpAndSettle();
    expect(adapter.sent[1].query['anchor'], isNull);
    expect(
      find.text('This saved message is no longer available.'),
      findsNothing,
    );
  });

  testWidgets('photo-only originals expose the prompt bookmark, not a reply', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'items': [
          {
            'id': 'photo-turn',
            'created_at': '2026-12-12T10:00:00Z',
            'prompt': '',
            'answer': '',
            'tokens': 0,
            'listing_ids': <String>[],
            'read_calls': <String>[],
            'photo_ids': ['photo'],
          },
        ],
        'next_page': null,
        'provider_consent_required': false,
        'message_max_chars': 2000,
        'conversation_id': 'thread-first',
      });
    await _show(
      tester,
      adapter,
      const AssistantScreen(conversationId: 'thread-first'),
    );
    expect(find.byTooltip('Bookmark your prompt'), findsOneWidget);
    expect(find.byTooltip('Bookmark this reply'), findsNothing);
  });
}

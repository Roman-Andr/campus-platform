import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _source = 'source-thread';
const _branch = 'independent-branch';
const _anchor = 'completed-turn';

Map<String, Object?> _history(String id, {bool source = false}) => {
  'items': [
    if (source) ...[
      _exchange('blank-prompt', '', 'Not a text pair'),
      _exchange('blank-answer', 'Also not a text pair', ''),
      _exchange(_anchor, 'Original question', 'Original reply'),
    ],
  ],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'conversation_id': id,
};

Map<String, Object?> _exchange(String id, String prompt, String answer) => {
  'id': id,
  'created_at': '2026-12-12T10:00:00Z',
  'prompt': prompt,
  'answer': answer,
  'tokens': 32,
  'listing_ids': <String>[],
  'read_calls': <String>[],
};

class _BranchAuth extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;

  void signOut() =>
      state = const AsyncData(AuthenticationStatus.unauthenticated);
}

Future<({GoRouter router, AuthStorage storage, _BranchAuth auth})> _mount(
  WidgetTester tester,
  FakeHttpAdapter adapter,
) async {
  final auth = _BranchAuth();
  final storage = AuthStorage(campusSecureStorage, isWeb: true);
  await storage.write(const AuthToken(accessToken: 'first-test-account'));
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  final container = ProviderContainer.test(
    overrides: [
      authStorageProvider.overrideWithValue(storage),
      authStatusProvider.overrideWith(() => auth),
      campusApiProvider.overrideWithValue(CampusApi(dio)),
      networkStatusProvider.overrideWithValue(true),
    ],
  );
  await container.read(authStatusProvider.future);
  final router = GoRouter(
    initialLocation: AppRoutes.assistantFor(_source),
    routes: [
      GoRoute(
        path: AppRoutes.assistant,
        builder: (_, state) {
          final id = state.uri.queryParameters['conversation'];
          return AssistantScreen(key: ValueKey(id), conversationId: id);
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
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
  return (router: router, storage: storage, auth: auth);
}

Future<void> _openBranch(WidgetTester tester) async {
  final action = find.byTooltip('Branch from this message');
  expect(action, findsOneWidget);
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('branch stays unavailable during document disclosure', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history(_source, source: true));
    await _mount(tester, adapter);
    final branch = find.byTooltip(
      'Branch from this message',
      skipOffstage: false,
    );
    expect(branch, findsOneWidget);
    await tester.tap(find.byTooltip('Choose a document'));
    await tester.pumpAndSettle();
    expect(find.textContaining('goes to the Campus server'), findsOneWidget);
    expect(branch, findsNothing);
    expect(adapter.sent.map((request) => request.method), ['GET']);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(branch, findsOneWidget);
    expect(adapter.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('branch is explicit, stable on retry, and leaves source draft', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history(_source, source: true))
      ..replyProblem(503, 'ai-unavailable')
      ..reply(201, {
        'id': _branch,
        'created_at': '2026-12-12T10:00:00Z',
        'title': 'My branch',
        'is_default': false,
      })
      ..reply(200, _history(_branch));
    final runtime = await _mount(tester, adapter);
    await tester.enterText(find.byType(TextField), 'Unsent source draft');
    await tester.pumpAndSettle();
    await _openBranch(tester);
    expect(adapter.sent.map((request) => request.method), ['GET']);
    final dialogInput = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogInput, 'My branch');
    await tester.tap(find.text('Create branch'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Create branch'));
    await tester.pumpAndSettle();

    final posts = adapter.sent.where((request) => request.method == 'POST');
    expect(posts, hasLength(2));
    expect(
      posts.every((r) => r.path.endsWith('/conversations/$_source/branches')),
      isTrue,
    );
    expect(posts.first.json, {'turn_id': _anchor, 'title': 'My branch'});
    expect(posts.last.json, posts.first.json);
    expect(posts.first.headers[idempotencyKeyHeader], isNotNull);
    expect(
      posts.last.headers[idempotencyKeyHeader],
      posts.first.headers[idempotencyKeyHeader],
    );
    expect(adapter.sent.last.query['conversation_id'], _branch);
    expect(find.text('Unsent source draft'), findsNothing);
    runtime.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Unsent source draft'), findsOneWidget);
    expect(find.text('Original question'), findsOneWidget);
  });

  testWidgets(
    'old branch dialog disappears without a request on account change',
    (tester) async {
      final adapter = FakeHttpAdapter()
        ..reply(200, _history(_source, source: true));
      final runtime = await _mount(tester, adapter);
      await _openBranch(tester);
      await runtime.storage.write(
        const AuthToken(accessToken: 'other-test-account'),
      );
      runtime.auth.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(adapter.sent.map((request) => request.method), ['GET']);
    },
  );
}

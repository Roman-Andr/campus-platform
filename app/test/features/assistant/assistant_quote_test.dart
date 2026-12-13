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
import 'package:campus/src/features/assistant/presentation/assistant_quote.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _fragment = 'A🧪 useful passage';
const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const _source = {
  'id': 'source-turn',
  'created_at': '2026-12-12T10:00:00Z',
  'prompt': 'Previous prompt',
  'answer': 'Visible reply with **styling**',
  'tokens': 15,
  'listing_ids': <String>[],
  'read_calls': <String>[],
};
const _history = {
  'items': [_source],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'photo_limit': 4,
  'conversation_id': 'concrete-default',
};
const _fragments = {
  'version': 'v1',
  'fragments': [
    {'ordinal': 0, 'text': _fragment, 'digest': _digest},
  ],
};

class _QuoteStatus extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;

  void signOut() =>
      state = const AsyncData(AuthenticationStatus.unauthenticated);
}

Future<({AuthStorage storage, _QuoteStatus auth})> _mount(
  WidgetTester tester,
  FakeHttpAdapter adapter, {
  ValueNotifier<bool>? showAssistant,
}) async {
  final auth = _QuoteStatus();
  final storage = AuthStorage(campusSecureStorage, isWeb: true);
  await storage.write(const AuthToken(accessToken: 'quote-fixture-owner'));
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  final container = ProviderContainer.test(
    overrides: [
      campusApiProvider.overrideWithValue(CampusApi(dio)),
      authStatusProvider.overrideWith(() => auth),
      authStorageProvider.overrideWithValue(storage),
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
        home: showAssistant == null
            ? const AssistantScreen()
            : ValueListenableBuilder(
                valueListenable: showAssistant,
                builder: (_, visible, _) => visible
                    ? const AssistantScreen()
                    : const Scaffold(body: Text('Replacement page')),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (storage: storage, auth: auth);
}

Future<void> _openQuote(WidgetTester tester) async {
  final action = find.byTooltip('Quote from this reply');
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void main() {
  test('selection maps UTF-16 to scalar offsets without splitting emoji', () {
    expect(
      assistantQuoteSelection(
        _fragment,
        const TextSelection(baseOffset: 3, extentOffset: 1),
      ),
      (start: 1, end: 2, text: '🧪'),
    );
    expect(
      assistantQuoteSelection(
        _fragment,
        const TextSelection(baseOffset: 2, extentOffset: 3),
      ),
      isNull,
    );
    expect(
      assistantQuoteSelection(
        'a' * 401,
        const TextSelection(baseOffset: 0, extentOffset: 401),
      ),
      isNull,
    );
  });

  testWidgets('selects canonical text and requires distinct Attach and Send', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history)
      ..reply(200, _fragments)
      ..route(
        (_) => ResponseBody(
          Stream<Uint8List>.value(
            utf8.encode(
              'event: done\ndata: ${jsonEncode({
                'exchange': {..._source, 'id': 'new-turn'},
              })}\n\n',
            ),
          ),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/event-stream'],
          },
        ),
      );
    await _mount(tester, adapter);
    await tester.enterText(find.byType(TextField), 'My editable draft');
    await _openQuote(tester);
    final fragment = tester.widget<SelectableText>(
      find.byKey(const ValueKey(('quote-fragment', 0))),
    );
    expect(fragment.data, _fragment);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Attach quote'),
          )
          .onPressed,
      isNull,
    );
    fragment.onSelectionChanged!(
      const TextSelection(baseOffset: 1, extentOffset: 3),
      SelectionChangedCause.tap,
    );
    await tester.pumpAndSettle();
    expect(adapter.sent.map((r) => r.method), ['GET', 'GET']);
    await tester.tap(find.text('Attach quote'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.text('My editable draft'), findsOneWidget);
    expect(adapter.sent.map((r) => r.method), ['GET', 'GET']);
    expect(adapter.sent[1].query['conversation_id'], 'concrete-default');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    final request = adapter.sent.last;
    expect(request.method, 'POST');
    expect(request.query['conversation_id'], 'concrete-default');
    expect(request.json, {
      'text': 'My editable draft',
      'quote': {
        'version': 'v1',
        'turn_id': 'source-turn',
        'ordinal': 0,
        'start': 1,
        'end': 2,
        'digest': _digest,
      },
    });
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('unmount dismisses only the old private quote route', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history)
      ..reply(200, _fragments);
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    await _mount(tester, adapter, showAssistant: show);
    await _openQuote(tester);
    expect(find.text(_fragment), findsOneWidget);
    show.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Replacement page'), findsOneWidget);
    expect(find.byType(AssistantQuoteDialog), findsNothing);
    expect(find.text(_fragment), findsNothing);
  });

  testWidgets('failed read, Cancel and account switch attach nothing', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, _history)
      ..replyProblem(404, 'not-found')
      ..reply(200, _fragments)
      ..reply(200, _fragments);
    final runtime = await _mount(tester, adapter);
    await _openQuote(tester);
    expect(find.byType(AssistantQuoteDialog), findsNothing);
    expect(find.byType(InputChip), findsNothing);
    await _openQuote(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNothing);
    await _openQuote(tester);
    await runtime.storage.write(
      const AuthToken(accessToken: 'different-account'),
    );
    runtime.auth.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(AssistantQuoteDialog), findsNothing);
    expect(find.text(_fragment), findsNothing);
    expect(find.byType(InputChip), findsNothing);
    expect(adapter.sent.every((r) => r.method == 'GET'), isTrue);
  });
}

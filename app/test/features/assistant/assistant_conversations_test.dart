import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_conversation_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_conversations.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
  'conversation_id': 'thread-1',
  'conversation_title': 'Planning',
};

const _exchange = {
  'id': 'exchange-1',
  'created_at': '2026-12-12T10:00:00Z',
  'prompt': 'Question',
  'answer': 'Reply',
  'tokens': 5,
  'listing_ids': <String>[],
  'read_calls': <String>[],
};

void main() {
  testWidgets(
    'closing the picker during delete recovers from missing history',
    (tester) async {
      final api = _ConversationsFixture();
      final adapter = FakeHttpAdapter();
      adapter.reply(200, {
        ..._history,
        'items': [_exchange],
      });
      adapter.route(
        (_) => api.deleted.isCompleted
            ? problemBody(404, 'not_found')
            : jsonBody(200, _history),
      );
      adapter.reply(200, {
        ..._history,
        'conversation_id': 'main',
        'conversation_title': null,
      });
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final router = GoRouter(
        initialLocation: '/chats/assistant?conversation=thread-1',
        routes: [
          GoRoute(
            path: '/chats/assistant',
            builder: (_, state) {
              final id = state.uri.queryParameters['conversation'];
              return AssistantScreen(key: ValueKey(id), conversationId: id);
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            assistantConversationApiProvider.overrideWithValue(api),
            assistantApiProvider.overrideWithValue(
              AssistantApi(CampusApi(dio).assistant),
            ),
            networkStatusProvider.overrideWithValue(true),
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
      expect(find.text('Reply'), findsOneWidget);
      await tester.tap(find.byTooltip('Assistant conversations'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete conversation'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Delete conversation'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AssistantConversations), findsNothing);
      api.deleted.complete();
      await tester.pumpAndSettle();
      expect(adapter.sent.map((r) => r.query['conversation_id']), [
        'thread-1',
        'thread-1',
        null,
      ]);
      expect(find.text('Reply'), findsNothing);
      expect(
        tester
            .widget<AssistantScreen>(find.byType(AssistantScreen))
            .conversationId,
        isNull,
      );
    },
  );

  test(
    'typed branch request carries only source, anchor and an optional title',
    () async {
      final adapter = FakeHttpAdapter()
        ..reply(201, {
          'id': 'branch-1',
          'created_at': '2026-12-12T10:00:00Z',
          'title': 'Independent draft',
          'is_default': false,
        });
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final api = AssistantConversationApi(CampusApi(dio).assistant);
      final branch = await api.branch(
        conversationId: 'thread-1',
        turnId: 'exchange-1',
        title: 'Independent draft',
        key: 'branch-retry-test',
        cancel: CancelToken(),
      );
      expect(branch.id, 'branch-1');
      final request = adapter.sent.single;
      expect(request.method, 'POST');
      expect(request.path, endsWith('/conversations/thread-1/branches'));
      expect(request.json, {
        'turn_id': 'exchange-1',
        'title': 'Independent draft',
      });
      expect(request.headers[idempotencyKeyHeader], 'branch-retry-test');
    },
  );

  test(
    'threads every assistant request but preserves the legacy default',
    () async {
      final adapter = FakeHttpAdapter();
      adapter.reply(200, _history);
      adapter.reply(200, _history);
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
      adapter.reply(204, null);
      const action = {
        'id': 'card-1',
        'operation': 'reserve_giveaway',
        'label': 'Book this item',
        'consequence': 'The item is held for you.',
        'target_id': 'item-1',
        'target_label': 'Example',
        'parameters': <String, Object?>{},
        'state': 'rejected',
        'expires_at': '2099-12-03T10:10:00Z',
      };
      adapter.reply(200, action);
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final api = AssistantApi(CampusApi(dio).assistant);
      final cancel = CancelToken();

      final history = await api.history(cancel, conversationId: 'thread-1');
      expect(history.conversationTitle, 'Planning');
      await api.history(cancel);
      final replies = await api
          .send('Question', 'send-key', cancel, conversationId: 'thread-1')
          .toList();
      expect(replies.single, isA<AssistantDone>());
      await api.clear('clear-key', cancel, conversationId: 'thread-1');
      await api.resolve(
        AssistantActionCard.fromJson(action),
        AssistantDecision.reject,
        'reject-key',
        cancel,
        conversationId: 'thread-1',
      );
      expect(adapter.sent.map((request) => request.query['conversation_id']), [
        'thread-1', // history
        null, // legacy history
        'thread-1', // send
        'thread-1', // clear
        'thread-1', // reject
      ]);
    },
  );

  testWidgets(
    'searches and renames before explicitly selecting a conversation',
    (tester) async {
      final api = _ConversationsFixture();
      AssistantConversationChoice? selected;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [assistantConversationApiProvider.overrideWithValue(api)],
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    selected = await showDialog<AssistantConversationChoice>(
                      context: context,
                      builder: (_) => const AssistantConversations(
                        currentId: 'thread-main',
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Main conversation'), findsOneWidget);
      expect(find.text('Planning'), findsOneWidget);
      expect(selected, isNull);

      await tester.enterText(find.byType(TextField), 'Planning');
      await tester.tap(find.byTooltip('Search conversations'));
      await tester.pumpAndSettle();
      expect(api.queries, [null, 'Planning']);
      expect(find.text('Main conversation'), findsNothing);

      await tester.tap(find.byTooltip('Rename conversation'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Semester planning');
      await tester.pump();
      await tester.tap(find.text('Save name'));
      await tester.pumpAndSettle();
      expect(api.renames, ['Semester planning']);
      expect(selected, isNull);
      await tester.tap(find.text('Semester planning'));
      await tester.pumpAndSettle();
      expect(selected, (id: 'thread-1', deleted: false));
    },
  );
}

class _ConversationsFixture implements AssistantConversationApi {
  final queries = <String?>[];
  final renames = <String>[];
  String _title = 'Planning';

  @override
  Future<PageAssistantConversationOutput> list(
    CancelToken cancel, {
    String? query,
    String? cursor,
  }) async {
    queries.add(query);
    return PageAssistantConversationOutput(
      items: [
        if (query == null)
          AssistantConversationOutput(
            id: 'thread-main',
            title: null,
            createdAt: DateTime.utc(2026, 12, 12),
            isDefault: true,
          ),
        AssistantConversationOutput(
          id: 'thread-1',
          title: _title,
          createdAt: DateTime.utc(2026, 12, 12),
          isDefault: false,
        ),
      ],
      nextPage: null,
    );
  }

  @override
  Future<void> rename(
    String id,
    String title,
    String key,
    CancelToken cancel,
  ) async {
    expect(id, 'thread-1');
    _title = title;
    renames.add(title);
  }

  @override
  Future<AssistantConversationOutput> create(String key, CancelToken cancel) =>
      throw UnimplementedError();

  @override
  Future<AssistantConversationOutput> branch({
    required String conversationId,
    required String turnId,
    required String key,
    required CancelToken cancel,
    String? title,
  }) => throw StateError('Branching is not enabled in this UI.');

  @override
  Future<void> delete(String id, String key, CancelToken cancel) async {
    await deleted.future;
    if (cancel.isCancelled) throw cancel.cancelError!;
  }

  final deleted = Completer<void>();
}

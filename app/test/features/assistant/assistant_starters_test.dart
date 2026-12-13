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
import 'package:campus/src/features/assistant/presentation/assistant_context.dart';
import 'package:campus/src/features/assistant/presentation/assistant_document.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _excludedNotice =
    'In official reference mode, the selected excerpt was not sent to the model.';

const _history = {
  'items': <Object?>[],
  'next_page': null,
  'provider_consent_required': false,
  'message_max_chars': 2000,
};

class _StarterApi implements AssistantApi {
  _StarterApi({this.providerConsentRequired = false});

  final bool providerConsentRequired;
  Completer<void>? delayHistory;
  final prompts = <String>[];
  final targets = <AssistantContextRef?>[];
  final documents = <String?>[];
  bool excludeDocument = false;
  bool failClear = false;
  int clearCalls = 0;

  @override
  Future<AssistantHistory> history(
    CancelToken cancel, {
    String? cursor,
    String? conversationId,
  }) async {
    await delayHistory?.future;
    return AssistantHistory.fromJson({
      ..._history,
      'provider_consent_required': providerConsentRequired,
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
    prompts.add(text);
    targets.add(context);
    documents.add(documentExcerpt);
    return Stream.value(
      AssistantDone(
        AssistantExchange.fromJson({
          'id': 'exchange-1',
          'created_at': '2026-12-03T10:00:00Z',
          'prompt': text,
          'answer': 'A reply',
          'tokens': 32,
          if (excludeDocument)
            'action_notices': [
              {
                'document_excluded': true,
                'text': _excludedNotice,
                'options': <Object?>[],
              },
            ],
          'listing_ids': <String>[],
          'read_calls': <String>[],
        }),
      ),
    );
  }

  @override
  Future<void> clear(
    String key,
    CancelToken cancel, {
    String? conversationId,
  }) async {
    clearCalls++;
    if (failClear) throw StateError('Synthetic clear failure');
  }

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
  }) => throw UnimplementedError();
}

class _DocumentAuth extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;
}

Future<void> _mount(
  WidgetTester tester,
  _StarterApi api, {
  Locale locale = const Locale('en'),
  bool online = true,
  AssistantContextTarget? target,
  bool document = false,
  VoidCallback? onDocumentPick,
}) async {
  final storage = AuthStorage(campusSecureStorage, isWeb: true);
  if (document) {
    await storage.write(
      const AuthToken(accessToken: 'synthetic-document-user'),
    );
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        assistantApiProvider.overrideWithValue(api),
        networkStatusProvider.overrideWithValue(online),
        if (document) ...[
          authStatusProvider.overrideWith(_DocumentAuth.new),
          authStorageProvider.overrideWithValue(storage),
          assistantDocumentPickerProvider.overrideWithValue((label) async {
            expect(label, 'Documents (PDF, DOCX, TXT)');
            onDocumentPick?.call();
            return XFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              name: 'Rules.pdf',
              path: 'Rules.pdf',
              mimeType: 'application/pdf',
            );
          }),
          assistantDocumentPreviewProvider.overrideWithValue(({
            required fileFormat,
            required body,
            cancelToken,
          }) async {
            expect(fileFormat, AssistantDocumentFormat.pdf);
            expect(body, [1, 2, 3]);
            return const AssistantDocumentPreview(
              excerptMaxChars: 250,
              sections: [
                AssistantDocumentSection(page: 1, text: 'Page one selection.'),
                AssistantDocumentSection(
                  page: 2,
                  text: 'Page two is not selected.',
                ),
              ],
            );
          }),
        ],
        if (target != null)
          assistantContextPreviewProvider.overrideWith(
            (ref, request) async => AssistantContextPreview(
              target: AssistantContextRef(
                kind: request.target.kind,
                id: request.target.id,
              ),
              title: 'Campus desk',
            ),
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
        locale: locale,
        home: AssistantScreen(initialContext: target),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _attachFirstPage(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Choose a document'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Choose a document'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Include this page'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Attach selected text'));
  await tester.pumpAndSettle();
}

void main() {
  const attached = (
    kind: AssistantContextKind.listing,
    id: '01a26b06-70d7-7c10-9a52-1c927a70c7a6',
  );

  test('assistant attachment links contain opaque IDs only', () {
    final location = assistantContextLocation(attached)!;
    final uri = Uri.parse(location);
    expect(uri.path, '/chats/assistant');
    expect(uri.queryParameters, {
      'context-kind': 'listing',
      'context-id': attached.id,
    });
    expect(readAssistantContext(uri), attached);
    expect(
      readAssistantContext(
        Uri.parse(
          '/chats/assistant?context-kind=club&context-id=private%20text',
        ),
      ),
      isNull,
    );
    expect(
      readAssistantContext(
        uri.replace(
          queryParameters: {
            ...uri.queryParameters,
            'context-kind': 'unsupported',
          },
        ),
      ),
      isNull,
    );
  });

  testWidgets('card navigation keeps a removable draft and clears its URL', (
    tester,
  ) async {
    final api = _StarterApi();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              const Scaffold(body: AssistantContextButton(target: attached)),
        ),
        GoRoute(
          path: assistantContextPath,
          builder: (context, state) =>
              AssistantScreen(initialContext: readAssistantContext(state.uri)),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantApiProvider.overrideWithValue(api),
          networkStatusProvider.overrideWithValue(true),
          assistantContextPreviewProvider.overrideWith(
            (ref, request) async => AssistantContextPreview(
              target: AssistantContextRef(
                kind: request.target.kind,
                id: request.target.id,
              ),
              title: 'Campus desk',
            ),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask the assistant'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Campus desk'), findsOneWidget);
    expect(api.prompts, isEmpty);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Keep this draft');
    await tester.tap(find.byTooltip('Remove attached card'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.queryParameters, isEmpty);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep this draft');
    expect(api.prompts, isEmpty);
  });

  testWidgets(
    'chooses document pages without auto-sending or altering the draft',
    (tester) async {
      final api = _StarterApi();
      var picks = 0;
      await _mount(tester, api, document: true, onDocumentPick: () => picks++);
      final field = find.byType(TextField);
      await tester.enterText(field, 'Summarize only this.');
      await tester.tap(find.byTooltip('Choose a document'));
      await tester.pumpAndSettle();
      expect(find.textContaining('goes to the Campus server'), findsOneWidget);
      expect(picks, 0);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(picks, 0);
      expect(api.prompts, isEmpty);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Summarize only this.',
      );
      await tester.tap(find.byTooltip('Choose a document'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Choose a document'));
      await tester.pumpAndSettle();
      expect(picks, 1);
      expect(find.text('Page one selection.'), findsOneWidget);
      expect(api.prompts, isEmpty);
      final attach = find.widgetWithText(FilledButton, 'Attach selected text');
      expect(tester.widget<FilledButton>(attach).onPressed, isNull);
      await tester.tap(find.text('Include this page'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(attach).onPressed, isNotNull);
      await tester.tap(attach);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(InputChip, 'Rules.pdf'), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Summarize only this.',
      );
      expect(api.prompts, isEmpty);
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
      expect(api.prompts, ['Summarize only this.']);
      expect(api.documents, ['Page one selection.']);
      expect(find.byType(InputChip), findsNothing);
    },
  );

  testWidgets(
    'official reference explains exclusion and keeps the excerpt for the next send',
    (tester) async {
      final api = _StarterApi()..excludeDocument = true;
      await _mount(tester, api, document: true);
      final field = find.byType(TextField);
      await tester.enterText(field, 'When does the library close?');
      await _attachFirstPage(tester);
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
      expect(find.text(_excludedNotice), findsOneWidget);
      final document = find.widgetWithText(InputChip, 'Rules.pdf');
      expect(document, findsOneWidget);
      api.excludeDocument = false;
      await tester.enterText(field, 'Summarize this.');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send message'));
      await tester.pumpAndSettle();
      expect(api.documents, ['Page one selection.', 'Page one selection.']);
      expect(document, findsNothing);
    },
  );

  testWidgets('only successful clear removes a pending document selection', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api, document: true);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Keep my draft.');
    await _attachFirstPage(tester);
    final document = find.widgetWithText(InputChip, 'Rules.pdf');
    expect(document, findsOneWidget);

    Future<void> showClear() async {
      await tester.tap(find.byTooltip('Clear history'));
      await tester.pumpAndSettle();
    }

    Future<void> confirmClear() async {
      await showClear();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
      await tester.pumpAndSettle();
    }

    await showClear();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(document, findsOneWidget);
    expect(api.clearCalls, 0);

    api.failClear = true;
    await confirmClear();
    expect(document, findsOneWidget);
    expect(api.clearCalls, 1);

    api.failClear = false;
    await confirmClear();
    expect(document, findsNothing);
    expect(api.clearCalls, 2);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep my draft.');
    expect(api.prompts, isEmpty);
  });

  testWidgets('an attached card stays in an editable draft until send', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api, target: attached);
    expect(find.widgetWithText(InputChip, 'Campus desk'), findsOneWidget);
    expect(api.prompts, isEmpty);
    await tester.enterText(find.byType(TextField), 'Tell me about this');
    await tester.pump();
    expect(api.prompts, isEmpty);
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(api.prompts, ['Tell me about this']);
    expect(api.targets.single?.id, attached.id);
    expect(api.targets.single?.kind, AssistantContextKind.listing);
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('removing a card does not erase or submit the draft', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api, target: attached);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Existing draft');
    await tester.pump();
    await tester.tap(find.byTooltip('Remove attached card'));
    await tester.pump();
    expect(find.byType(InputChip), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'Existing draft');
    expect(api.prompts, isEmpty);
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(api.targets, [null]);
  });

  testWidgets('starters fill an editable draft without sending or replacing', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api);
    final field = find.byType(TextField);
    final composer = tester.widget<TextField>(field).controller!;
    final starters = find.byType(ActionChip);
    expect(starters, findsNWidgets(4));
    expect(
      find.widgetWithText(ActionChip, "What's happening on campus today?"),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(ActionChip, 'Find a free study room'),
      findsOneWidget,
    );

    await tester.enterText(field, 'My draft');
    await tester.pump();
    expect(
      tester.widgetList<ActionChip>(starters).map((chip) => chip.onPressed),
      everyElement(isNull),
    );
    await tester.tap(find.widgetWithText(ActionChip, 'Show my bookings'));
    expect(composer.text, 'My draft');
    expect(api.prompts, isEmpty);

    await tester.enterText(field, '');
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, 'Show my bookings'));
    await tester.pump();
    expect(composer.text, 'Show my bookings');
    expect(composer.selection, const TextSelection.collapsed(offset: 16));
    expect(api.prompts, isEmpty);
    await tester.enterText(field, 'Show my bookings for today');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await tester.pumpAndSettle();
    expect(api.prompts, ['Show my bookings for today']);
    expect(starters, findsNothing);
  });

  testWidgets(
    'Russian starters expose a label and support keyboard activation',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final api = _StarterApi();
      await _mount(tester, api, locale: const Locale('ru'));
      expect(
        find.widgetWithText(ActionChip, 'Что сегодня в кампусе?'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(ActionChip, 'Покажи мои брони'),
        findsOneWidget,
      );
      const label = 'Найди свободную аудиторию';
      expect(find.bySemanticsLabel(label), findsWidgets);
      Focus.of(tester.element(find.text(label))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      final composer = tester
          .widget<TextField>(find.byType(TextField))
          .controller!;
      expect(composer.text, 'Найди свободную аудиторию');
      semantics.dispose();
      expect(api.prompts, isEmpty);
    },
  );

  testWidgets('starters stay unavailable offline and without consent', (
    tester,
  ) async {
    final offline = _StarterApi();
    await _mount(tester, offline, online: false);
    expect(find.byType(ActionChip), findsNothing);
    expect(offline.prompts, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    final noConsent = _StarterApi(providerConsentRequired: true);
    await _mount(tester, noConsent);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(noConsent.prompts, isEmpty);
  });

  testWidgets('starters disappear while the empty history is refreshing', (
    tester,
  ) async {
    final api = _StarterApi();
    await _mount(tester, api);
    expect(find.byType(ActionChip), findsNWidgets(4));

    final pending = Completer<void>();
    api.delayHistory = pending;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending.complete();
    await refresh;
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(4));
    expect(api.prompts, isEmpty);
  });
}

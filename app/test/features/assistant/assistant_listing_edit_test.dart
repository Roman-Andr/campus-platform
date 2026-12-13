import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _preview = {
  'before': {'title': 'Old lamp', 'description': 'Pick up any time'},
  'after': {'title': 'Desk lamp', 'description': 'Pick up after 18:00'},
};

const _card = {
  'id': 'edit-1',
  'operation': 'edit_own_listing_text',
  'label': 'Edit my listing',
  'target_id': 'listing-1',
  'target_label': 'Old lamp',
  'consequence': 'Only title and description change',
  'state': 'proposed',
  'expires_at': '2099-12-03T10:10:00Z',
};

FakeHttpAdapter _history({required bool includePreview}) =>
    FakeHttpAdapter()..reply(200, {
      'items': [
        {
          'id': 'exchange-1',
          'created_at': '2026-12-03T10:00:00Z',
          'prompt': 'Edit my listing',
          'answer': 'Review the proposed edit',
          'tokens': 12,
          'listing_ids': <String>[],
          'read_calls': <String>[],
          'actions': [
            {
              ..._card,
              'parameters': {if (includePreview) 'listing_edit': _preview},
            },
          ],
        },
      ],
      'next_page': null,
      'provider_consent_required': false,
      'message_max_chars': 2000,
    });

Widget _screen(FakeHttpAdapter adapter, {String? conversationId}) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return ProviderScope(
    overrides: [
      assistantApiProvider.overrideWithValue(
        AssistantApi(CampusApi(dio).assistant),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: AssistantScreen(conversationId: conversationId),
    ),
  );
}

void main() {
  testWidgets('shows exact before and after then uses dedicated confirmation', (
    tester,
  ) async {
    final adapter = _history(includePreview: true)
      ..reply(200, {
        ..._card,
        'state': 'executed',
        'parameters': {'listing_edit': _preview},
      });
    await tester.pumpWidget(_screen(adapter, conversationId: 'active-thread'));
    await tester.pumpAndSettle();
    expect(find.text('Before'), findsNWidgets(2));
    expect(find.text('After'), findsNWidgets(2));
    expect(find.text('Old lamp'), findsNWidgets(2));
    expect(find.text('Desk lamp'), findsOneWidget);
    expect(find.text('Pick up any time'), findsOneWidget);
    expect(find.text('Pick up after 18:00'), findsOneWidget);
    expect(adapter.sent.where((request) => request.method == 'POST'), isEmpty);
    await tester.ensureVisible(find.text('Apply edit'));
    await tester.tap(find.text('Apply edit'));
    await tester.pumpAndSettle();

    final post = adapter.sent.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(post.path, endsWith('/actions/edit-1/confirm-listing-edit'));
    expect(post.query['conversation_id'], 'active-thread');
    expect(post.data, isNull);
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets('cannot confirm when the before-and-after preview is absent', (
    tester,
  ) async {
    final adapter = _history(includePreview: false);
    await tester.pumpWidget(_screen(adapter));
    await tester.pumpAndSettle();

    final apply = find.widgetWithText(FilledButton, 'Apply edit');
    await tester.ensureVisible(apply);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(adapter.sent.where((request) => request.method == 'POST'), isEmpty);
  });
}

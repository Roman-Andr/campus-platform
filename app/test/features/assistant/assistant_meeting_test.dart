import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/presentation/assistant_action_view.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _room = '01890a5d-ac96-774b-bcce-b302099a8057';
const _invitation = {
  'resource_id': _room,
  'resource_name': 'Lecture hall',
  'timezone': 'Europe/Moscow',
  'starts_at': '2099-12-03T07:00:00Z',
  'ends_at': '2099-12-03T07:30:00Z',
};

const _choice = '01890a5d-ac97-774b-bcce-b302099a8057';
const _selection =
    '/api/v1/me/assistant/messages/turn-1/meeting-options/$_choice';
const _confirmation = '/api/v1/me/assistant/actions/proposed-1/confirm';
const _proposed = {
  'id': 'proposed-1',
  'operation': 'book_resource_slot',
  'label': 'Book this resource',
  'consequence': 'This reserves the room.',
  'target_id': _room,
  'target_label': 'Lecture hall',
  'parameters': {
    'meeting_size': 4,
    'starts_at': '2099-12-03T10:00:00+03:00',
    'meeting_ends_at': '2099-12-03T10:30:00+03:00',
    'timezone': 'Europe/Moscow',
    'slot_count': 1,
  },
  'state': 'proposed',
  'expires_at': '2099-12-03T06:10:00Z',
};

Future<void> _screen(
  WidgetTester tester,
  ValueNotifier<String> state, {
  required Locale locale,
}) async {
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: state,
          builder: (context, value, child) => AssistantActionView(
            onConfirm: () => state.value = 'executed',
            card: AssistantActionCard.fromJson({
              'id': 'proposal-id',
              'operation': 'book_resource_slot',
              'label': 'Book this resource',
              'consequence': 'This reserves the room.',
              'target_id': _room,
              'target_label': 'Lecture hall',
              'parameters': {
                'meeting_size': 4,
                'starts_at': '2099-12-03T10:00:00+03:00',
                'meeting_ends_at': '2099-12-03T10:30:00+03:00',
                'timezone': 'Europe/Moscow',
                'slot_count': 1,
              },
              'state': value,
              'expires_at': '2099-12-03T06:10:00Z',
              if (value != 'proposed') 'meeting_invitation': _invitation,
            }),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _MeetingOwner extends AuthStatus {
  @override
  Future<AuthenticationStatus> build() async =>
      AuthenticationStatus.authenticated;
}

void main() {
  testWidgets('room choice only prepares a card; confirmation is separate', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final adapter = FakeHttpAdapter()
      ..route((request) {
        return switch (request.path) {
          _selection => jsonBody(200, _proposed),
          _confirmation => jsonBody(200, {
            ..._proposed,
            'state': 'executed',
            'meeting_invitation': _invitation,
          }),
          _ => jsonBody(200, {
            'items': [
              {
                'id': 'turn-1',
                'created_at': '2099-12-03T06:00:00Z',
                'prompt': 'Find a meeting for four',
                'answer': 'Choose a room.',
                'tokens': 0,
                'listing_ids': <String>[],
                'read_calls': <String>[],
                'action_notices': [
                  {
                    'text': 'Choose a meeting slot, then confirm to book it.',
                    'meeting_choices': [
                      {
                        ..._invitation,
                        'id': _choice,
                        'meeting_capacity': 5,
                        'group_size': 4,
                        'resource_version': 1,
                        'slot_count': 1,
                        'expires_at': '2099-12-03T06:10:00Z',
                      },
                    ],
                  },
                ],
              },
            ],
            'next_page': null,
            'provider_consent_required': false,
            'message_max_chars': 2000,
            'conversation_id': 'meeting-thread',
          }),
        };
      });
    final dio = Dio()..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final storage = AuthStorage(campusSecureStorage, isWeb: true);
    await storage.write(const AuthToken(accessToken: 'meeting-owner'));
    final container = ProviderContainer.test(
      overrides: [
        authStorageProvider.overrideWithValue(storage),
        authStatusProvider.overrideWith(_MeetingOwner.new),
        networkStatusProvider.overrideWithValue(true),
        assistantApiProvider.overrideWithValue(
          AssistantApi(CampusApi(dio).assistant),
        ),
      ],
    );
    await container.read(authStatusProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: CampusTheme.build(PaletteId.lavender, Brightness.light),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const AssistantScreen(conversationId: 'meeting-thread'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsNothing);
    expect(find.text('Meeting invitation'), findsNothing);

    final roomOption = find.ancestor(
      of: find.textContaining('Lecture hall · '),
      matching: find.byType(OutlinedButton),
    );
    await tester.ensureVisible(roomOption);
    await tester.tap(roomOption);
    await tester.pumpAndSettle();
    List<SentRequest> writes() =>
        adapter.sent.where((request) => request.method == 'POST').toList();
    expect(writes().map((request) => request.path), [_selection]);
    expect(writes().single.data, isNull);
    expect(writes().single.query['conversation_id'], 'meeting-thread');
    expect(find.text('Group size: 4'), findsOneWidget);
    expect(find.text('Meeting invitation'), findsNothing);
    expect(find.text('Edit'), findsNothing);

    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    await tester.ensureVisible(confirm);
    final staleConfirm = tester.widget<FilledButton>(confirm).onPressed!;
    final navigator = Navigator.of(tester.element(confirm));
    final covered = navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Cover the assistant')),
      ),
    );
    await tester.pumpAndSettle();
    staleConfirm();
    await tester.pumpAndSettle();
    expect(writes().map((request) => request.path), [_selection]);
    navigator.pop();
    await covered;
    await tester.pumpAndSettle();

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(writes().map((request) => request.path), [
      _selection,
      _confirmation,
    ]);
    expect(find.text('Meeting invitation'), findsOneWidget);
  });

  for (final (language, prefix, addition) in [
    ('en', 'Join our meeting at Lecture hall.', 'Bring your notes.'),
    ('ru', 'Приглашаю на встречу: Lecture hall.', 'Возьмите записи.'),
  ]) {
    final locale = Locale(language);
    final l10n = lookupAppLocalizations(locale);

    testWidgets('confirmed meeting invitation can only be copied ($language)', (
      tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copied;
      var copyAttempts = 0;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          if (++copyAttempts == 1) {
            throw PlatformException(code: 'clipboard_unavailable');
          }
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _screen(tester, ValueNotifier('proposed'), locale: locale);
      final invitation = find.text(l10n.assistantMeetingInvitation);
      final copy = find.text(l10n.assistantMeetingInvitationCopy);
      expect(find.text(l10n.assistantMeetingGroupSize(4)), findsOneWidget);
      expect(invitation, findsNothing);

      await tester.tap(find.text(l10n.assistantActionConfirm));
      await tester.pumpAndSettle();
      await tester.tap(invitation);
      await tester.pumpAndSettle();
      final editor = find.byType(TextField);
      final draft = tester.widget<TextField>(editor).controller!.text;
      expect(draft, startsWith(prefix));
      final link = Uri.parse(draft.substring(draft.lastIndexOf('https://')));
      expect(link.path, '/resources/$_room');
      expect(link.queryParameters.keys, ['at']);
      expect(
        DateTime.parse(link.queryParameters['at']!),
        DateTime.parse(_invitation['starts_at']!),
      );
      expect(link.userInfo, isEmpty);
      expect(link.fragment, isEmpty);
      expect(draft, isNot(contains('/my/resource-bookings')));
      expect(draft, isNot(contains('proposal-id')));
      expect(copied, isNull);

      final edited = '$draft\n$addition';
      await tester.enterText(editor, edited);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copied, isNull);
      expect(
        find.text(l10n.assistantMeetingInvitationCopyFailed),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(editor).controller!.text, edited);

      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copyAttempts, 2);
      expect(copied, edited);
      expect(find.text(l10n.assistantMeetingInvitationCopied), findsOneWidget);
      expect(
        find.text(l10n.assistantMeetingInvitationCopyFailed),
        findsNothing,
      );
      expect(find.text(l10n.chatSend), findsNothing);
      expect(find.byTooltip(l10n.assistantSend), findsNothing);
    });

    testWidgets('failed booking exposes no invitation ($language)', (
      tester,
    ) async {
      await _screen(tester, ValueNotifier('failed'), locale: locale);
      expect(find.text(l10n.assistantActionFailed), findsOneWidget);
      expect(find.text(l10n.assistantMeetingInvitation), findsNothing);
    });
  }
}

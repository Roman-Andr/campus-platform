import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/auth/auth_service.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

const _decision = 'decision-1';
const _appeal = 'appeal-1';
const _base = '/api/v1/appeals';
const _sources = '$_base/decisions';
const _path = '$_sources/$_decision';
const _reason = 'Evidence was overlooked';
const _moderationReason = 'Original moderation reason';
const _resolutionReason = 'The decision was reconsidered';
const _at = '2024-01-03T10:04:00Z';

class _AppealServer {
  _AppealServer({this.blocked = false}) : adapter = FakeHttpAdapter(me: null) {
    adapter.route((request) {
      switch (request.path) {
        case '/api/v1/auth/sign-in':
        case '/api/v1/auth/token/refresh':
          return jsonBody(200, {
            ...tokensJson(1),
            'user': _user,
            'account_block': blocked
                ? {
                    'decision_id': _decision,
                    'reason': _moderationReason,
                    'ends_at': null,
                  }
                : null,
          });
        case '/api/v1/auth/sign-out':
          return jsonBody(204);
        case mePath:
          return blocked
              ? problemBody(
                  403,
                  'account_blocked',
                  extra: {'detail': _moderationReason},
                )
              : jsonBody(200, _user);
        case _path:
          return jsonBody(200, _source(filed: filed || otherPartyFiled));
        case _sources:
          if (request.queryParameters['cursor'] == 'older') {
            return jsonBody(200, {
              'items': [
                _source(
                  target: 'content_hide',
                  objectId: 'listing-3',
                  caseId: 'case-3',
                ),
              ],
              'next_page': null,
            });
          }
          return jsonBody(200, {
            'items': [_source()],
            'next_page': 'older',
          });
        case _base:
          if (otherPartyFilesOnSubmit) {
            otherPartyFiled = true;
            return problemBody(409, 'appeal_exists');
          }
          filed = true;
          if (dropSubmissionResponse) {
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'Connection lost after commit',
            );
          }
          return jsonBody(201, _result);
        case '$_base/$_appeal':
          return filed ? jsonBody(200, _result) : problemBody(404, 'not_found');
        default:
          return problemBody(404, 'not_found');
      }
    });
  }

  final FakeHttpAdapter adapter;
  final bool blocked;
  bool dropSubmissionResponse = false;
  bool filed = false;
  bool otherPartyFilesOnSubmit = false;
  bool otherPartyFiled = false;
  bool resolved = false;

  static final _user = {
    ...userJson,
    ...filledProfileJson,
    'city_timezone': 'Europe/Minsk',
  };

  Map<String, Object?> _source({
    bool filed = false,
    String? target,
    String? objectId,
    String? caseId,
  }) => {
    'decision_id': _decision,
    'target': target ?? (blocked ? 'account_block' : 'dispute_resolution'),
    'object_type': blocked ? 'user' : 'dispute',
    'object_id': objectId,
    'complaint_case_id': caseId,
    'occurred_at': _at,
    'reason': _moderationReason,
    'has_appeal': filed,
    'my_appeal_id': filed && !otherPartyFiled ? _appeal : null,
  };

  Map<String, Object?> get _result => {
    'id': _appeal,
    'decision_id': _decision,
    'target': blocked ? 'account_block' : 'dispute_resolution',
    'appellant_id': _user['id'],
    'reason': _reason,
    'created_at': _at,
    'deadline_at': '2024-01-06T10:04:00Z',
    'overdue': false,
    'outcome': resolved ? 'upheld' : null,
    'decided_at': resolved ? _at : null,
    'decision_reason': resolved ? _resolutionReason : null,
  };

  Iterable<SentRequest> get submissions => adapter.sent.where(
    (request) => request.path == _base && request.method == 'POST',
  );
}

Future<void> _submit(WidgetTester tester) async {
  final submit = find.text('File appeal');
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle(const Duration(milliseconds: 500));
}

void main() {
  testWidgets('blocked user files and tracks an appeal after a lost response', (
    tester,
  ) async {
    final server = _AppealServer(blocked: true)..dropSubmissionResponse = true;
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
      secure: const {},
    );
    final signingIn = container
        .read(authServiceProvider)
        .signIn(email: 'test@example.com', code: '123456');
    await tester.pumpAndSettle();
    await signingIn;
    await tester.pumpAndSettle();
    expect(find.text('Account blocked'), findsOneWidget);

    await tester.tap(find.text('Appeal the block'));
    await tester.pumpAndSettle();
    expect(find.text(_moderationReason), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), _reason);
    await _submit(tester);
    expect(find.text('File appeal'), findsOneWidget);
    expect(find.textContaining('connection', findRichText: true), findsWidgets);
    expect(server.filed, isTrue);

    server.dropSubmissionResponse = false;
    await _submit(tester);
    expect(find.text('Under review'), findsOneWidget);
    expect(find.textContaining('Target review date'), findsOneWidget);
    expect(find.textContaining('13:04'), findsWidgets);
    expect(find.textContaining('UTC+3'), findsWidgets);
    expect(server.submissions.length, greaterThan(1));
    final originalKey = server.submissions.first.headers[idempotencyKeyHeader];
    expect(originalKey, isA<String>());
    for (final request in server.submissions) {
      expect(request.headers[idempotencyKeyHeader], originalKey);
      expect(request.json, {'decision_id': _decision, 'reason': _reason});
    }

    server.resolved = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('Appeal upheld'), findsOneWidget);
    expect(find.text(_resolutionReason), findsOneWidget);

    final router = container.read(appRouterProvider);
    router.go(AppRoutes.appealsDecisionOf(_decision));
    await tester.pumpAndSettle();
    expect(find.text('View appeal'), findsOneWidget);
    expect(find.text('File appeal'), findsNothing);
    router.go(AppRoutes.settings);
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, AppRoutes.accountBlocked);
  });

  testWidgets('a race refreshes eligibility without showing the other appeal', (
    tester,
  ) async {
    final server = _AppealServer()..otherPartyFilesOnSubmit = true;
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
    );
    container
        .read(appRouterProvider)
        .go(AppRoutes.appealsDecisionOf(_decision));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), _reason);
    await _submit(tester);

    expect(
      find.text('An appeal has already been filed for this decision.'),
      findsOneWidget,
    );
    expect(find.text('File appeal'), findsNothing);
    expect(find.text('View appeal'), findsNothing);
    expect(server.submissions, hasLength(1));
  });

  testWidgets('foreign appeal and decision links show a localized refusal', (
    tester,
  ) async {
    final server = _AppealServer();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(
        const AppSettings(language: AppLanguage.russian),
      ),
      adapter: server.adapter,
    );
    final router = container.read(appRouterProvider);
    for (final location in [
      AppRoutes.appealOf(_appeal),
      AppRoutes.appealsDecisionOf('foreign-decision'),
    ]) {
      router.go(location);
      await tester.pumpAndSettle();
      expect(
        find.text('Это решение или апелляция вам недоступны.'),
        findsOneWidget,
      );
      expect(find.text(_moderationReason), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
    }
  });

  testWidgets('hidden-content entry finds matching decisions on later pages', (
    tester,
  ) async {
    final server = _AppealServer();
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server.adapter,
    );
    container
        .read(appRouterProvider)
        .go(AppRoutes.appealsFor(AppealTarget.contentHide, caseId: 'case-3'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hidden content'), findsOneWidget);
    expect(find.text('Dispute decision'), findsNothing);
    expect(
      server.adapter.sent
          .where((request) => request.path == _sources)
          .map((request) => request.query['cursor']),
      [null, 'older'],
    );
  });

  testWidgets(
    'a resolved object without an authorized decision cannot be appealed',
    (tester) async {
      final server = _AppealServer();
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server.adapter,
      );
      container
          .read(appRouterProvider)
          .go(
            AppRoutes.appealsFor(
              AppealTarget.disputeResolution,
              objectId: 'absent',
            ),
          );
      await tester.pumpAndSettle();

      expect(
        find.text('This decision or appeal is unavailable to you.'),
        findsOneWidget,
      );
      expect(find.text('File appeal'), findsNothing);
      expect(find.text('View appeal'), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
    },
  );
}

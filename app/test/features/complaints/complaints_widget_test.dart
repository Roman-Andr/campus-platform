import 'dart:async';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/design_system/theme/campus_colors.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/complaints/presentation/complaint_form.dart';
import 'package:campus/src/features/complaints/presentation/complaints_screen.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import 'fixtures.dart';

const _reported = (
  id: 'message-1',
  text: 'Text of reported message',
  sentAt: '03:30',
  photoCount: 1,
);
const _additional = (
  id: 'message-2',
  text: 'Additional message',
  sentAt: '03:31',
  photoCount: 0,
);
const _unselected = (
  id: 'message-3',
  text: 'Unselected conversation text',
  sentAt: '03:32',
  photoCount: 0,
);
const _send = 'Send report';

class _Viewer extends MyProfile {
  @override
  Future<UserOutput?> build() async =>
      UserOutput.fromJson({...userJson, ...filledProfileJson});
}

Future<void> _pump(
  WidgetTester tester,
  FakeHttpAdapter adapter,
  Widget child, {
  bool compact = false,
}) async {
  tester.view.physicalSize = compact
      ? const Size(360, 800)
      : const Size(900, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
    ..httpClientAdapter = adapter;
  addTearDown(dio.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        campusApiProvider.overrideWithValue(CampusApi(dio)),
        myProfileProvider.overrideWith(_Viewer.new),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(
          extensions: [CampusColors.forBrightness(Brightness.light)],
        ),
        builder: compact
            ? (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              )
            : null,
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  FakeHttpAdapter adapter, {
  bool message = false,
  bool compact = false,
}) async {
  await _pump(
    tester,
    adapter,
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(
            openComplaintForm(
              context,
              type: message
                  ? ComplaintTargetType.message
                  : ComplaintTargetType.profile,
              id: message ? _reported.id : 'other-user',
              message: message ? _reported : null,
              otherMessages: message ? [_additional, _unselected] : const [],
            ),
          ),
          child: const Text('Open report'),
        ),
      ),
    ),
    compact: compact,
  );
  await tester.tap(find.text('Open report'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('previews evidence and repeats a lost answer with the same key', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, complaintReasonsJson)
      ..failTimeout()
      ..reply(200, complaintJson);
    await _open(tester, adapter, message: true, compact: true);

    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, _send))
          .onPressed,
      isNull,
    );
    expect(find.text('Malformed reason'), findsNothing);
    expect(find.text(_reported.text), findsOneWidget);
    expect(find.text('1 photo'), findsOneWidget);
    expect(find.text(_additional.text), findsNothing);
    expect(find.text(_unselected.text), findsNothing);
    expect(find.text('1 message attached'), findsOneWidget);

    await _tap(tester, 'Spam');
    await _tap(tester, 'Choose more messages');
    await _tap(tester, _additional.text);
    await _tap(tester, 'Attach selected');
    expect(find.text(_additional.text), findsOneWidget);
    expect(find.text(_unselected.text), findsNothing);
    expect(find.text('2 messages attached'), findsOneWidget);

    await _tap(tester, _send);
    expect(
      find.text(lookupAppLocalizations(const Locale('en')).errorNetwork),
      findsOneWidget,
    );
    await _tap(tester, _send);
    expect(find.text('Report received. Under review'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final requests = adapter.sent
        .where((request) => request.method == 'POST')
        .toList();
    expect(requests, hasLength(2));
    expect(requests.first.json, {
      'target_type': 'message',
      'target_id': 'message-1',
      'reason_id': 'reason-1',
      'message_ids': ['message-2'],
    });
    expect(requests.last.json, requests.first.json);
    expect(requests.first.headers[idempotencyKeyHeader], isNotEmpty);
    expect(
      requests.last.headers[idempotencyKeyHeader],
      requests.first.headers[idempotencyKeyHeader],
    );
  });

  testWidgets('refreshes invalid reasons and localizes a forbidden report', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, complaintReasonsJson)
      ..replyProblem(422, 'complaint_reason_invalid')
      ..reply(200, complaintReasonsJson)
      ..replyProblem(403, 'forbidden');
    await _open(tester, adapter);

    await _tap(tester, 'Spam');
    await _tap(tester, _send);
    expect(
      find.text('This reason is no longer available. Choose another reason.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, _send))
          .onPressed,
      isNull,
    );
    expect(
      adapter.sent.where((request) => request.method == 'GET'),
      hasLength(2),
    );

    await _tap(tester, 'Spam');
    await _tap(tester, _send);
    expect(
      find.text(lookupAppLocalizations(const Locale('en')).errorForbidden),
      findsOneWidget,
    );
    final request = adapter.sent.last;
    expect(request.json['target_type'], 'profile');
    expect(request.json.containsKey('message_ids'), isFalse);
  });

  testWidgets('reads paginated statuses and only the author hidden endpoint', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..route((options) {
        if (options.path == '/api/v1/complaint-reasons') {
          return jsonBody(200, complaintReasonsJson);
        }
        if (options.path == '/api/v1/me/hidden-content') {
          return jsonBody(200, {
            'items': [
              {
                'case_id': 'case-2',
                'target_type': 'review',
                'target_id': 'review-1',
                'hidden_at': '2026-11-16T00:30:00Z',
                'source': 'weight',
                'reasons': [
                  {
                    'code': 'spam',
                    'name': 'Hidden reason',
                    'rules_clause': '2.1',
                  },
                ],
              },
            ],
          });
        }
        expect(options.path, '/api/v1/complaints');
        final cursor = options.queryParameters['cursor'];
        if (cursor == null) {
          return jsonBody(200, {
            'items': [complaintJson],
            'next_page': 'second-page',
          });
        }
        expect(cursor, 'second-page');
        return jsonBody(200, {
          'items': [
            {
              ...complaintJson,
              'status': 'confirmed',
              'reviewed_at': '2026-11-16T02:00:00Z',
            },
          ],
          'next_page': null,
        });
      });

    await _pump(tester, adapter, const ComplaintsScreen());
    expect(find.text('Under review'), findsOneWidget);
    expect(find.textContaining('03:30'), findsOneWidget);
    await _tap(tester, 'Older reports');
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.textContaining('05:00'), findsOneWidget);

    await _tap(tester, 'Hidden content');
    expect(find.text('Hidden reason'), findsOneWidget);
    expect(find.text('Under review'), findsOneWidget);
    expect(find.textContaining('03:30'), findsOneWidget);
  });

  testWidgets('shows a forbidden hidden-content response without any reasons', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..route((options) {
        return switch (options.path) {
          '/api/v1/complaint-reasons' => jsonBody(200, complaintReasonsJson),
          '/api/v1/complaints' => jsonBody(200, {
            'items': <Object?>[],
            'next_page': null,
          }),
          '/api/v1/me/hidden-content' => problemBody(403, 'forbidden'),
          _ => throw StateError('Unexpected request ${options.path}'),
        };
      });
    await _pump(tester, adapter, const ComplaintsScreen());
    await _tap(tester, 'Hidden content');
    expect(
      find.text(lookupAppLocalizations(const Locale('en')).errorForbidden),
      findsOneWidget,
    );
    expect(find.text('Under review'), findsNothing);
  });
}

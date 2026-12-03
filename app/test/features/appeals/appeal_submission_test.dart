import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/mutation_keys.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/notification_route.dart';
import 'package:campus/src/features/appeals/application/appeals.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

void main() {
  test('manual retry keeps the key for an unchanged request', () async {
    final adapter = FakeHttpAdapter()
      ..failConnection()
      ..replyProblem(503, 'service_unavailable')
      ..replyProblem(422, 'validation_failed');
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    var generated = 0;
    final submission = AppealSubmission(
      AppealsClient(dio),
      keys: MutationKeys(generate: () => 'key-${++generated}'),
    );
    const initial = AppealInput(decisionId: 'decision-1', reason: 'My reason');
    const edit = AppealInput(decisionId: 'decision-1', reason: 'New reason');
    for (final body in [initial, initial, edit]) {
      await expectLater(submission.send(body), throwsA(isA<DioException>()));
    }

    expect(
      adapter.sent.map((request) => request.headers[idempotencyKeyHeader]),
      ['key-1', 'key-1', 'key-2'],
    );
    expect(adapter.sent[0].json, adapter.sent[1].json);
    expect(adapter.sent[2].json['reason'], 'New reason');
  });

  test('moderation payloads open their corresponding appeal routes', () {
    expect(
      notificationRoute('moderation.decided', {'appeal_id': 'appeal-1'}),
      AppRoutes.appealOf('appeal-1'),
    );
    expect(
      notificationRoute('moderation.decided', {'decision_id': 'decision-1'}),
      AppRoutes.appealsDecisionOf('decision-1'),
    );
    expect(
      notificationRoute('moderation.hidden', {
        'case_id': 'case-1',
        'hidden': true,
      }),
      AppRoutes.appealsFor(AppealTarget.contentHide, caseId: 'case-1'),
    );
    expect(
      notificationRoute('moderation.hidden', {
        'case_id': 'case-1',
        'hidden': false,
      }),
      isNull,
    );
    expect(
      notificationRoute('moderation.decided', {'dispute_id': 'dispute-1'}),
      AppRoutes.disputeOf('dispute-1'),
    );
  });
}

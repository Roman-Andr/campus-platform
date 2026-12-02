import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/mutation_keys.dart';
import 'package:campus/src/features/complaints/application/complaints.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

import 'fixtures.dart';

void main() {
  test('a lost answer keeps the same key and accepts a 200 replay', () async {
    final adapter = FakeHttpAdapter()
      ..failTimeout()
      ..reply(200, complaintJson)
      ..reply(201, complaintJson);
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    var nextKey = 0;
    final submission = ComplaintSubmission(
      CampusApi(dio).complaints,
      keys: MutationKeys(generate: () => 'key-${++nextKey}'),
    );
    const input = ComplaintInput(
      targetType: ComplaintTargetType.message,
      targetId: 'message-1',
      reasonId: 'reason-1',
      messageIds: ['message-2'],
    );

    await expectLater(
      submission.send(input),
      throwsA(
        isA<DioException>().having(
          ApiFailure.from,
          'failure',
          isA<NetworkFailure>(),
        ),
      ),
    );
    expect((await submission.send(input)).messageIds, [
      'message-1',
      'message-2',
    ]);
    expect((await submission.send(input)).id, 'complaint-1');

    expect(
      adapter.sent.map((request) => request.headers[idempotencyKeyHeader]),
      ['key-1', 'key-1', 'key-2'],
    );
    expect(adapter.sent[0].json, adapter.sent[1].json);
    expect(adapter.sent[1].json['message_ids'], ['message-2']);
  });
}

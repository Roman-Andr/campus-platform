import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/features/disputes/application/disputes.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';
import 'fixtures.dart';

void main() {
  test(
    'opening accepts 201 and 200 and scopes a retry to its payload',
    () async {
      final network = FakeHttpAdapter()
        ..failConnection()
        ..reply(201, disputeJson())
        ..reply(200, disputeJson());
      final dio = Dio()..httpClientAdapter = network;
      addTearDown(dio.close);
      final submission = DisputeSubmission(DisputesClient(dio));
      const initial = DisputeOpenInput(
        listingId: 'listing-1',
        interactionId: 'request-1',
        kind: DisputeKind.notReturned,
        reason: 'First statement',
      );
      const edited = DisputeOpenInput(
        listingId: 'listing-1',
        interactionId: 'request-1',
        kind: DisputeKind.notReturned,
        reason: 'Edits to the statement',
      );

      await expectLater(submission.send(initial), throwsA(isA<DioException>()));
      final created = await submission.send(initial);
      final duplicate = await submission.send(edited);

      expect(created.id, duplicate.id);
      final [first, retry, changed] = network.sent;
      expect(first.json, retry.json);
      expect(
        first.headers['Idempotency-Key'],
        retry.headers['Idempotency-Key'],
      );
      expect(
        changed.headers['Idempotency-Key'],
        isNot(first.headers['Idempotency-Key']),
      );
      expect(changed.json, {
        'listing_id': 'listing-1',
        'interaction_id': 'request-1',
        'kind': 'not_returned',
        'reason': 'Edits to the statement',
      });
    },
  );
}

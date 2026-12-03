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

  test(
    'organizer retries the same body and gets a new key after removal',
    () async {
      final network = FakeHttpAdapter()
        ..failConnection()
        ..failConnection()
        ..reply(200, {
          'listing_id': 'event-1',
          'organizer_id': 'organizer',
          'registered': 4,
          'votes': 2,
          'threshold': 2,
          'not_held': true,
          'organizer_mark': null,
          'dispute': null,
          'dispute_deadline': null,
          'participant_marks': <Object?>[],
          'vote_opens_at': '2027-01-20T00:00:00Z',
          'vote_closes_at': '2027-01-27T00:00:00Z',
          'can_vote': false,
          'can_dispute': false,
          'voted': false,
          'vote_reason_max_length': 500,
          'server_time': '2027-01-22T00:00:00Z',
        });
      final dio = Dio()..httpClientAdapter = network;
      addTearDown(dio.close);
      final submission = DisputeSubmission(DisputesClient(dio));
      final client = EventNoShowsClient(dio);
      const initial = EventDisputeOpenInput(
        reason: 'The event took place.',
        attachmentFileIds: ['file-1'],
      );
      Future<EventNoShowOutput> send(EventDisputeOpenInput input) =>
          submission.sendEvent(client, listingId: 'event-1', input: input);

      await expectLater(send(initial), throwsA(isA<DioException>()));
      await expectLater(send(initial), throwsA(isA<DioException>()));
      await send(const EventDisputeOpenInput(reason: 'The event took place.'));

      final [first, retry, edited] = network.sent;
      expect(first.path, '/api/v1/listings/event-1/event/no-show/dispute');
      expect(first.json, {
        'reason': 'The event took place.',
        'attachment_file_ids': ['file-1'],
      });
      expect(retry.json, first.json);
      expect(
        retry.headers['Idempotency-Key'],
        first.headers['Idempotency-Key'],
      );
      expect(edited.json, {'reason': 'The event took place.'});
      expect(
        edited.headers['Idempotency-Key'],
        isNot(first.headers['Idempotency-Key']),
      );
    },
  );
}

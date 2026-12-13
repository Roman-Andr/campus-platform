import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/features/chat/application/chat_reaction_overlay.dart';
import 'package:campus/src/features/chat/data/chat_reactions_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

void main() {
  test(
    'uses the generated batch and stable per-intent mutation keys',
    () async {
      final fake = FakeHttpAdapter(chatReactions: null)
        ..reply(200, {
          'items': [
            {
              'message_id': 'a',
              'own_kind': 'love',
              'counts': [
                {'kind': 'love', 'count': 2},
              ],
            },
            {'message_id': 'b', 'own_kind': null, 'counts': <Object?>[]},
            {'message_id': 'foreign', 'own_kind': null, 'counts': <Object?>[]},
          ],
        })
        ..reply(204)
        ..reply(204);
      final marked = <PrivateDocumentRequest>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
        ..httpClientAdapter = fake
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              expect(options.followRedirects, isFalse);
              expect(options.headers['Cache-Control'], 'no-cache, no-store');
              marked.add(
                options.extra[privateDocumentRequestExtra]!
                    as PrivateDocumentRequest,
              );
              handler.next(options);
            },
          ),
        );
      addTearDown(() => dio.close(force: true));
      var owner = Object();
      final current = owner;
      final api = GeneratedChatReactionsApi(CampusApi(dio), () => owner);

      final rows = await api.list('chat', ['a', 'b'], current, CancelToken());
      expect(rows.keys, ['a', 'b']);
      expect(rows['a']?.counts.single, (
        choice: ChatReactionChoice.love,
        count: 2,
      ));
      expect(rows['a']?.own, ChatReactionChoice.love);
      expect(rows['b']?.own, isNull);
      await api.set(
        'chat',
        'a',
        ChatReactionChoice.sad,
        'put-key',
        current,
        CancelToken(),
      );
      await api.set('chat', 'a', null, 'remove-key', current, CancelToken());
      expect(fake.sent.map((r) => r.method), ['GET', 'PUT', 'DELETE']);
      expect(fake.sent[0].uri.queryParametersAll['message_id'], ['a', 'b']);
      expect(fake.sent[1].json, {'kind': 'sad'});
      expect(fake.sent[1].headers[idempotencyKeyHeader], 'put-key');
      expect(fake.sent[2].headers[idempotencyKeyHeader], 'remove-key');
      expect(fake.sent[2].data, isNull);
      expect(marked.map((m) => m.maxRequestBytes), [0, 64, 0]);
      expect(marked.map((m) => m.maxResponseBytes), [32768, 0, 0]);
      owner = Object();
      await expectLater(
        api.list('chat', ['a'], current, CancelToken()),
        throwsStateError,
      );
      expect(fake.sent, hasLength(3));
    },
  );
}

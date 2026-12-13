import 'dart:async';

import 'package:campus/src/features/chat/application/chat_reaction_overlay.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Read = ({
  List<String> ids,
  Object session,
  CancelToken cancel,
  Completer<Map<String, ChatReactionSummary>> done,
});
typedef _Write = ({
  String id,
  ChatReactionChoice? choice,
  String key,
  Object session,
  CancelToken cancel,
  Completer<void> done,
});

class _Api implements ChatReactionsApi {
  final reads = <_Read>[];
  final writes = <_Write>[];

  @override
  Future<Map<String, ChatReactionSummary>> list(
    String chatId,
    List<String> messageIds,
    Object session,
    CancelToken cancel,
  ) {
    expect(chatId, 'chat');
    final done = Completer<Map<String, ChatReactionSummary>>();
    reads.add((ids: messageIds, session: session, cancel: cancel, done: done));
    return done.future;
  }

  @override
  Future<void> set(
    String chatId,
    String messageId,
    ChatReactionChoice? choice,
    String key,
    Object session,
    CancelToken cancel,
  ) {
    expect(chatId, 'chat');
    final done = Completer<void>();
    writes.add((
      id: messageId,
      choice: choice,
      key: key,
      session: session,
      cancel: cancel,
      done: done,
    ));
    return done.future;
  }
}

const _like = ChatReactionSummary(
  counts: [(choice: ChatReactionChoice.like, count: 1)],
  own: ChatReactionChoice.like,
);
const _love = ChatReactionSummary(
  counts: [(choice: ChatReactionChoice.love, count: 2)],
  own: ChatReactionChoice.love,
);

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late _Api api;
  late ChatReactionOverlay overlay;
  late Object owner;

  setUp(() {
    api = _Api();
    owner = Object();
    overlay = ChatReactionOverlay(
      chatId: 'chat',
      api: api,
      currentSession: () => owner,
    )..setSession(owner);
  });
  tearDown(() => overlay.dispose());

  test('coalesces rows, reads at most 40, and ignores foreign IDs', () async {
    for (var i = 0; i < 41; i++) {
      overlay.mount('m$i');
    }
    await _flush();
    expect(api.reads.single.ids, hasLength(40));
    api.reads[0].done.complete({'m0': _like, 'foreign': _like});
    await _flush();
    expect(api.reads[1].ids, ['m40']);
    api.reads[1].done.complete({'m40': _love});
    await _flush();
    expect(overlay.summary('m0')?.own, ChatReactionChoice.like);
    expect(overlay.summary('m40')?.own, ChatReactionChoice.love);
    expect(overlay.summary('foreign'), isNull);
    overlay.unmount('m40');
    expect(overlay.summary('m40'), isNull);
  });

  test(
    'same-account session replacement ignores pending reads and writes',
    () async {
      overlay.mount('message');
      await _flush();
      final oldSession = owner;
      final write = overlay.choose('message', ChatReactionChoice.love);
      owner = Object();
      overlay.setSession(owner);
      await _flush();
      expect(api.reads[0].session, same(oldSession));
      expect(api.reads[1].session, same(owner));
      expect(api.writes.single.session, same(oldSession));
      expect(api.reads[0].cancel.isCancelled, isTrue);
      expect(api.writes.single.cancel.isCancelled, isTrue);
      api.reads[1].done.complete({'message': _like});
      api.reads[0].done.complete({'message': _love});
      api.writes.single.done.complete();
      expect(await write, isFalse);
      await _flush();
      expect(overlay.summary('message')?.own, ChatReactionChoice.like);
    },
  );

  test(
    'mutation invalidates a stale read and ambiguous retry reuses its key',
    () async {
      overlay.mount('message');
      await _flush();
      final attempt = overlay.choose('message', ChatReactionChoice.love);
      expect(overlay.busy('message'), isTrue);
      expect(await overlay.choose('message', ChatReactionChoice.like), isFalse);
      api.reads[0].done.complete({'message': _like});
      await _flush();
      expect(overlay.summary('message'), isNull);
      api.writes[0].done.completeError(StateError('unavailable'));
      expect(await attempt, isFalse);
      await _flush();
      final retry = overlay.choose('message', ChatReactionChoice.love);
      expect(api.writes[1].key, api.writes[0].key);
      api.writes[1].done.complete();
      expect(await retry, isTrue);
      api.reads[1].done.complete({'message': _like});
      await _flush();
      expect(overlay.summary('message'), isNull);
      api.reads[2].done.complete({'message': _love});
      await _flush();
      expect(overlay.summary('message')?.own, ChatReactionChoice.love);
      final remove = overlay.choose('message', null);
      expect(api.writes[2].choice, isNull);
      expect(api.writes[2].key, isNot(api.writes[1].key));
      api.writes[2].done.complete();
      expect(await remove, isTrue);
      await _flush();
      api.reads[3].done.complete({});
      await _flush();
      expect(overlay.summary('message'), isNull);
    },
  );

  test(
    'row recycling does not allow overlapping changes or reveal old counts',
    () async {
      overlay.mount('message');
      await _flush();
      final old = overlay.choose('message', ChatReactionChoice.like);
      overlay.unmount('message');
      overlay.mount('message');
      expect(await overlay.choose('message', ChatReactionChoice.love), isFalse);
      api.reads[0].done.complete({'message': _like});
      api.writes[0].done.complete();
      expect(await old, isFalse);
      await _flush();
      expect(overlay.summary('message'), isNull);
      api.reads[1].done.completeError(StateError('forbidden'));
      await _flush();
      expect(overlay.summary('message'), isNull);
      expect(overlay.busy('message'), isFalse);
    },
  );
}

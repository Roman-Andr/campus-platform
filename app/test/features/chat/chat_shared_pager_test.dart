import 'dart:async';

import 'package:campus/src/features/chat/application/chat_shared_pager.dart';
import 'package:flutter_test/flutter_test.dart';

ChatSharedItem _result(String id, {String chat = 'local'}) => ChatSharedItem(
  id: id,
  chatId: chat,
  messageId: 'message-$id',
  sequence: 7,
  kind: ChatSharedKind.links,
  linkLabels: ['https://example.invalid/$id'],
);

void main() {
  test('keeps cursor and scope for ordered, deduplicated results', () async {
    final first = _result('first');
    final next = _result('next');
    final calls = <(String, ChatSharedKind, String, String?)>[];
    final pager = ChatSharedPager(
      chatId: 'local',
      kind: ChatSharedKind.links,
      ownsScope: () => true,
      read: (chat, kind, query, cursor, _) async {
        calls.add((chat, kind, query, cursor));
        return cursor == null
            ? ChatSharedPage(items: [first], nextPage: 'cursor')
            : ChatSharedPage(items: [first, next]);
      },
    );
    addTearDown(pager.dispose);

    await pager.search('   campus   ');
    await pager.more();
    expect(calls, [
      ('local', ChatSharedKind.links, 'campus', null),
      ('local', ChatSharedKind.links, 'campus', 'cursor'),
    ]);
    expect(pager.items, [first, next]);
    expect(pager.origin(first)?.sequence, 7);
    expect(pager.hasMore, isFalse);
  });

  test('suppresses superseded search and revoked visibility', () async {
    final slow = Completer<ChatSharedPage>();
    final late = Completer<ChatSharedPage>();
    final newResult = _result('new');
    var ownsScope = true;
    final pager = ChatSharedPager(
      chatId: 'local',
      kind: ChatSharedKind.links,
      ownsScope: () => ownsScope,
      read: (_, _, query, _, _) => switch (query) {
        'old' => slow.future,
        'new' => Future.value(ChatSharedPage(items: [newResult])),
        _ => late.future,
      },
    );
    addTearDown(pager.dispose);

    final older = pager.search('old');
    await pager.search('new');
    slow.complete(ChatSharedPage(items: [_result('old')]));
    await older;
    expect(pager.items, [newResult]);

    final pending = pager.search('late');
    ownsScope = false;
    pager.invalidate();
    late.complete(ChatSharedPage(items: [_result('late')]));
    await pending;
    expect(pager.items, isEmpty);
    expect(pager.origin(newResult), isNull);
  });

  test(
    'rejects foreign records and drops rows when access refresh fails',
    () async {
      final first = _result('first');
      final pager = ChatSharedPager(
        chatId: 'local',
        kind: ChatSharedKind.links,
        ownsScope: () => true,
        read: (_, _, query, cursor, _) async {
          if (cursor != null) throw StateError('no longer visible');
          return query == 'foreign'
              ? ChatSharedPage(
                  items: [
                    first,
                    _result('bad', chat: 'foreign'),
                  ],
                )
              : ChatSharedPage(items: [first], nextPage: 'cursor');
        },
      );
      addTearDown(pager.dispose);

      await pager.search('foreign');
      expect(pager.items, isEmpty);
      expect(pager.error, isA<StateError>());
      await pager.search('');
      expect(pager.origin(first), first);
      await pager.more();
      expect(pager.items, isEmpty);
      expect(pager.error, isA<StateError>());
      expect(pager.origin(first), isNull);
    },
  );
}

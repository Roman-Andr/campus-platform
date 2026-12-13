import 'dart:async';

import 'package:campus/src/features/communities/subscription_feed_pager.dart';
import 'package:flutter_test/flutter_test.dart';

String _id(int n) => '10000000-1000-4000-8000-${n.toString().padLeft(12, '0')}';

SubscriptionFeedItem _listing(int n) => SubscriptionFeedItem(
  target: (kind: SubscriptionFeedKind.listing, id: _id(n), pageId: null),
  title: 'Listing $n',
  excerpt: 'Listing excerpt',
  createdAt: DateTime.utc(2026),
);

SubscriptionFeedItem _post(int n, int page) => SubscriptionFeedItem(
  target: (
    kind: SubscriptionFeedKind.pagePublication,
    id: _id(n),
    pageId: _id(page),
  ),
  title: 'Page publication $n',
  excerpt: 'Post preview',
  createdAt: DateTime.utc(2026),
);

SubscriptionFeedPage _page(List<SubscriptionFeedItem> items, [String? next]) =>
    SubscriptionFeedPage(items: items, nextCursor: next);

final class _Fixture {
  _Fixture() {
    pager = SubscriptionFeedPager(
      fetch: (scope, cursor, cancel) {
        reads.add((scope: scope, cursor: cursor, cancel: cancel));
        return fetch(scope, cursor, cancel);
      },
      authorizeOpen: (scope, target, cancel) {
        opens.add((scope: scope, target: target, cancel: cancel));
        return authorize(scope, target, cancel);
      },
      currentOwner: () => owner,
      viewAllowed: (_) => visibleView,
      locallyVisible: (_, target) => !denied.contains(target),
    );
    scope = SubscriptionFeedScope(owner);
    pager.bind(scope);
  }

  Object owner = Object();
  late final SubscriptionFeedScope scope;
  late final SubscriptionFeedPager pager;
  bool visibleView = true;
  final denied = <SubscriptionFeedTarget>{};

  final reads =
      <
        ({
          SubscriptionFeedScope scope,
          String? cursor,
          SubscriptionFeedCancellation cancel,
        })
      >[];
  final opens =
      <
        ({
          SubscriptionFeedScope scope,
          SubscriptionFeedTarget target,
          SubscriptionFeedCancellation cancel,
        })
      >[];

  FetchSubscriptionFeedPage fetch = (_, _, _) async => _page([]);
  AuthorizeSubscriptionFeedOpen authorize = (_, _, _) async =>
      SubscriptionFeedOpenDecision.allowed;
}

void main() {
  test(
    'bind is inert; stable server order with typed duplicate suppression',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      final listing = _listing(1);
      final post = _post(1, 8); // same ID string; distinct source kind
      final third = _listing(3);
      f.fetch = (_, cursor, _) async => switch (cursor) {
        null => _page([post, listing], 'opaque/snapshot?hint=1'),
        'opaque/snapshot?hint=1' => _page([listing, third]),
        _ => throw StateError('Unexpected cursor'),
      };
      expect(f.reads, isEmpty);
      expect(f.pager.state.status, SubscriptionFeedStatus.idle);
      expect(await f.pager.refresh(), isTrue);
      expect(f.pager.state.items, [post, listing]);
      expect(f.pager.state.hasMore, isTrue);
      expect(await f.pager.loadMore(), isTrue);
      expect(f.pager.state.items, [post, listing, third]);
      expect(f.reads.map((request) => request.cursor), [
        null,
        'opaque/snapshot?hint=1',
      ]);
      expect(f.pager.state.hasMore, isFalse);
      expect(f.opens, isEmpty);
    },
  );

  test(
    'failed append leaves prior cards and retry reuses the exact cursor',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      final first = _listing(1);
      var appended = 0;
      f.fetch = (_, cursor, _) async {
        if (cursor == null) return _page([first], 'opaque');
        if (++appended == 1) throw TimeoutException('synthetic network');
        return _page([_post(2, 8)]);
      };
      expect(await f.pager.refresh(), isTrue);
      expect(await f.pager.loadMore(), isFalse);
      expect(f.pager.state.status, SubscriptionFeedStatus.failedMore);
      expect(f.pager.state.items, [first]);
      expect(f.reads, hasLength(2));
      expect(await f.pager.loadMore(), isFalse);
      expect(await f.pager.retry(), isTrue);
      expect(f.reads.map((request) => request.cursor), [
        null,
        'opaque',
        'opaque',
      ]);
      expect(f.pager.state.items, hasLength(2));
    },
  );

  test('owner change hides old data immediately and a late response cannot resurface', () async {
    final f = _Fixture();
    addTearDown(f.pager.dispose);
    final delayed = Completer<SubscriptionFeedPage>();
    f.fetch = (_, _, _) => delayed.future;
    final request = f.pager.refresh();
    f.owner = Object();
    expect(f.pager.state.items, isEmpty);
    f.pager.recheckAccess();
    expect(f.reads.single.cancel.requested, isTrue);
    delayed.complete(_page([_listing(1)], 'old-owner'));
    expect(await request, isFalse);
    expect(f.pager.state.status, SubscriptionFeedStatus.idle);
    final replacement = SubscriptionFeedScope(f.owner);
    f.pager.bind(replacement);
    expect(f.reads, hasLength(1));
    f.fetch = (_, _, _) async => _page([_post(2, 8)]);
    expect(await f.pager.refresh(), isTrue);
    expect(f.reads.last.scope, same(replacement));
    expect(
      f.pager.state.items.single.target.kind,
      SubscriptionFeedKind.pagePublication,
    );
  });

  test(
    'new refresh invalidates older completion even in the same account',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      final delayed = Completer<SubscriptionFeedPage>();
      final newer = _post(2, 8);
      f.fetch = (_, _, _) => delayed.future;
      final old = f.pager.refresh();
      f.fetch = (_, _, _) async => _page([newer]);
      expect(await f.pager.refresh(), isTrue);
      delayed.complete(_page([_listing(1)], 'old-cursor'));
      expect(await old, isFalse);
      expect(f.pager.state.items, [newer]);
      expect(f.pager.state.hasMore, isFalse);
    },
  );

  test('observed membership change clears current rows and invalidates in-flight open', () async {
    final f = _Fixture();
    addTearDown(f.pager.dispose);
    final post = _post(1, 8);
    f.fetch = (_, _, _) async => _page([post], 'next');
    await f.pager.refresh();
    final delayed = Completer<SubscriptionFeedOpenDecision>();
    f.authorize = (_, _, _) => delayed.future;
    final open = f.pager.resolveOpen(post);
    expect(f.opens.single.target, post.target);
    f.denied.add(post.target);
    f.pager.invalidate();
    expect(f.opens.single.cancel.requested, isTrue);
    expect(f.pager.state.items, isEmpty);
    delayed.complete(SubscriptionFeedOpenDecision.allowed);
    expect(await open, isNull);
    expect(f.reads, hasLength(1)); // no hidden re-fetch
  });

  test(
    'live route selection is typed and an inaccessible row is removed',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      final listing = _listing(1);
      final post = _post(1, 8);
      f.fetch = (_, _, _) async => _page([listing, post]);
      await f.pager.refresh();
      expect(
        await f.pager.resolveOpen(_listing(1)),
        isNull,
      ); // stale tile, not actual loaded object
      expect(await f.pager.resolveOpen(listing), (
        kind: SubscriptionFeedRouteKind.listing,
        id: _id(1),
      ));
      expect(await f.pager.resolveOpen(post), (
        kind: SubscriptionFeedRouteKind.page,
        id: _id(8),
      ));
      expect(
        f.opens.last.target.id,
        _id(1),
      ); // authorizes exact post, then opens its page
      f.authorize = (_, _, _) async =>
          SubscriptionFeedOpenDecision.targetUnavailable;
      expect(await f.pager.resolveOpen(post), isNull);
      expect(f.pager.state.items, [listing]);
    },
  );

  test('opaque cursor cycles and a substituted source ID cannot replace accepted data', () async {
    final f = _Fixture();
    addTearDown(f.pager.dispose);
    final post = _post(1, 8);
    f.fetch = (_, _, _) async => _page([post], 'first');
    await f.pager.refresh();
    f.fetch = (_, _, _) async => _page([_post(1, 9)], 'second');
    expect(await f.pager.loadMore(), isFalse);
    expect(f.pager.state.items, [post]);
    f.fetch = (_, _, _) async => _page([_listing(2)], 'first');
    expect(await f.pager.retry(), isFalse);
    expect(f.pager.state.items, [post]);
  });

  test(
    'definitive feed denial clears all content; new epoch needs explicit load',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      f.fetch = (_, _, _) async => _page([_listing(1)], 'next');
      await f.pager.refresh();
      f.fetch = (_, _, _) async => throw const SubscriptionFeedAccessLost();
      expect(await f.pager.loadMore(), isFalse);
      expect(f.pager.state.items, isEmpty);
      expect(f.pager.state.status, SubscriptionFeedStatus.idle);
      expect(await f.pager.retry(), isFalse);
      expect(f.reads, hasLength(2));
    },
  );

  test(
    'bounded pilot window does not pretend it has all server history',
    () async {
      final f = _Fixture();
      addTearDown(f.pager.dispose);
      var count = 0;
      f.fetch = (_, _, _) async {
        final batch = List.generate(20, (_) => _listing(++count));
        return _page(batch, 'snapshot-$count');
      };
      expect(await f.pager.refresh(), isTrue);
      for (var i = 0; i < 9; i++) {
        expect(await f.pager.loadMore(), isTrue);
      }
      expect(f.pager.state.items, hasLength(200));
      expect(f.pager.state.windowFull, isTrue);
      expect(f.pager.state.hasMore, isFalse);
      expect(await f.pager.loadMore(), isFalse);
      expect(f.reads, hasLength(10));
    },
  );
}

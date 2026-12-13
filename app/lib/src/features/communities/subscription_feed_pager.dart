import 'dart:async';

enum SubscriptionFeedKind { listing, pagePublication, pagePoll }

/// Source identity is typed; a page row is not a listing even if IDs match.
/// The page and publication IDs must both be validated by the server.
typedef SubscriptionFeedTarget = ({
  SubscriptionFeedKind kind,
  String id,
  String? pageId,
});

/// Closed navigational intent. A page target is intentionally the exact page,
/// not an asserted exact-post deep link.
enum SubscriptionFeedRouteKind { listing, page }

typedef SubscriptionFeedRoute = ({SubscriptionFeedRouteKind kind, String id});

final class SubscriptionFeedItem {
  const SubscriptionFeedItem({
    required this.target,
    required this.title,
    required this.excerpt,
    required this.createdAt,
  });

  final SubscriptionFeedTarget target;
  final String title;
  final String excerpt;
  final DateTime createdAt;
}

final class SubscriptionFeedPage {
  SubscriptionFeedPage({
    required Iterable<SubscriptionFeedItem> items,
    required this.nextCursor,
  }) : items = List.unmodifiable(items);

  final List<SubscriptionFeedItem> items;
  final String? nextCursor;
}

/// Create a fresh scope for every exact auth epoch and visible feed view.
/// owner is an opaque in-memory session identity, not a credential.
final class SubscriptionFeedScope {
  SubscriptionFeedScope(this.owner);

  final Object owner;
}

final class SubscriptionFeedCancellation {
  final _cancelled = Completer<void>();

  bool get requested => _cancelled.isCompleted;
  Future<void> get whenRequested => _cancelled.future;

  void _cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// The transport must bind authenticated owner at dispatch, verify live
/// permissions on each read, keep the cursor as bounded opaque query data,
/// apply finite budgets, and return plain metadata only.
typedef FetchSubscriptionFeedPage = Future<SubscriptionFeedPage> Function(
  SubscriptionFeedScope scope,
  String? cursor,
  SubscriptionFeedCancellation cancel,
);

enum SubscriptionFeedOpenDecision { allowed, targetUnavailable, accessLost }

/// A route-specific fresh authorization port. Page items require a currently
/// readable source page + publication; a page link does not target a post.
typedef AuthorizeSubscriptionFeedOpen =
    Future<SubscriptionFeedOpenDecision> Function(
      SubscriptionFeedScope scope,
      SubscriptionFeedTarget target,
      SubscriptionFeedCancellation cancel,
    );

/// Throw only for a definitive denial of the whole owner feed, not a missing
/// single item or a temporary transport failure.
final class SubscriptionFeedAccessLost implements Exception {
  const SubscriptionFeedAccessLost();
}

enum SubscriptionFeedStatus {
  idle,
  loading,
  ready,
  loadingMore,
  failedInitial,
  failedMore,
}

final class SubscriptionFeedState {
  const SubscriptionFeedState._({
    this.status = SubscriptionFeedStatus.idle,
    this.items = const [],
    this.hasMore = false,
    this.windowFull = false,
  });

  final SubscriptionFeedStatus status;
  final List<SubscriptionFeedItem> items;
  final bool hasMore;
  // A deliberate in-memory pilot cap, not end-of-server-history.
  final bool windowFull;
}

/// One active account/view, no provider, disk cache or automatic reload.
/// A changes event is an invalidation pulse; consume [state] at delivery
/// rather than queuing previous view snapshots across session/route changes.
final class SubscriptionFeedPager {
  SubscriptionFeedPager({
    required this._fetch,
    required this._authorizeOpen,
    required Object? Function() currentOwner,
    required this._viewAllowed,
    required this._locallyVisible,
  }) : _owner = currentOwner;

  static const pageLimit = 20;
  static const cursorLimit = 1024;
  static const windowLimit = 200;
  static const pageBudget = 50;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final FetchSubscriptionFeedPage _fetch;
  final AuthorizeSubscriptionFeedOpen _authorizeOpen;
  final Object? Function() _owner;
  final bool Function(SubscriptionFeedScope) _viewAllowed;
  final bool Function(SubscriptionFeedScope, SubscriptionFeedTarget)
  _locallyVisible;
  final _changes = StreamController<void>.broadcast();

  SubscriptionFeedScope? _scope;
  SubscriptionFeedCancellation? _request;
  SubscriptionFeedCancellation? _opening;
  bool _disposed = false;
  String? _cursor;
  final _targets = <(SubscriptionFeedKind, String), SubscriptionFeedTarget>{};
  final _nextValues = <String>{};
  SubscriptionFeedState _state = const SubscriptionFeedState._();

  Stream<void> get changes => _changes.stream;

  SubscriptionFeedState get state {
    final scope = _scope;
    return scope != null && _eligible(scope)
        ? _state
        : const SubscriptionFeedState._();
  }

  void bind(SubscriptionFeedScope? scope) {
    if (_disposed) return;
    if (identical(_scope, scope)) {
      recheckAccess();
      return;
    }
    _scope = scope;
    _clear();
  }

  /// Host invokes on membership/follow/block/visibility changes, logout, or
  /// explicit leaving/route cover as appropriate. Never refreshes by itself.
  void invalidate() {
    if (_disposed) return;
    _clear();
    recheckAccess();
  }

  void recheckAccess() {
    final scope = _scope;
    if (scope == null || _disposed) return;
    if (!_eligible(scope)) {
      _scope = null;
      _clear();
    } else if (_state.items.any(
      (item) => !_locallyVisible(scope, item.target),
    )) {
      _clear();
    }
  }

  Future<bool> refresh() {
    final scope = _scope;
    if (scope == null || !_eligible(scope)) {
      recheckAccess();
      return Future.value(false);
    }
    _clear();
    return _load(scope, null);
  }

  Future<bool> loadMore() {
    final scope = _scope;
    final cursor = _cursor;
    if (scope == null ||
        !_eligible(scope) ||
        cursor == null ||
        _request != null ||
        _state.status != SubscriptionFeedStatus.ready) {
      recheckAccess();
      return Future.value(false);
    }
    return _load(scope, cursor);
  }

  Future<bool> retry() {
    final scope = _scope;
    if (scope == null || !_eligible(scope) || _request != null) {
      recheckAccess();
      return Future.value(false);
    }
    return switch (_state.status) {
      SubscriptionFeedStatus.failedInitial => _load(scope, null),
      SubscriptionFeedStatus.failedMore when _cursor != null => _load(
        scope,
        _cursor,
      ),
      _ => Future.value(false),
    };
  }

  /// No blind route or lookup from an old list tile; gate exact published row
  /// again after async authorization. Host must route immediately while its
  /// visible scope is still current. Destination route also reauthorizes.
  Future<SubscriptionFeedRoute?> resolveOpen(SubscriptionFeedItem item) async {
    final scope = _scope;
    if (scope == null ||
        !_eligible(scope) ||
        !_contains(item) ||
        !_locallyVisible(scope, item.target) ||
        _opening != null) {
      recheckAccess();
      return null;
    }
    final cancel = SubscriptionFeedCancellation();
    _opening = cancel;
    try {
      final decision = await _authorizeOpen(scope, item.target, cancel);
      if (!identical(_opening, cancel) ||
          cancel.requested ||
          !_eligible(scope)) {
        recheckAccess();
        return null;
      }
      if (decision == SubscriptionFeedOpenDecision.accessLost) {
        _loseScope();
        return null;
      }
      if (!_contains(item) || !_locallyVisible(scope, item.target)) {
        recheckAccess();
        return null;
      }
      if (decision == SubscriptionFeedOpenDecision.targetUnavailable) {
        _set(
          SubscriptionFeedState._(
            status: _state.status,
            items: List.unmodifiable(
              _state.items.where((value) => !identical(value, item)),
            ),
            hasMore: _state.hasMore,
            windowFull: _state.windowFull,
          ),
        );
        return null;
      }
      return switch (item.target.kind) {
        SubscriptionFeedKind.listing => (
          kind: SubscriptionFeedRouteKind.listing,
          id: item.target.id,
        ),
        SubscriptionFeedKind.pagePublication || SubscriptionFeedKind.pagePoll =>
          (kind: SubscriptionFeedRouteKind.page, id: item.target.pageId!),
      };
    } on SubscriptionFeedAccessLost {
      if (identical(_opening, cancel) && _eligible(scope)) _loseScope();
      return null;
    } on Object {
      recheckAccess();
      return null;
    } finally {
      if (identical(_opening, cancel)) _opening = null;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _scope = null;
    _clear();
    unawaited(_changes.close());
  }

  Future<bool> _load(SubscriptionFeedScope scope, String? cursor) async {
    final cancel = SubscriptionFeedCancellation();
    _request = cancel;
    final more = cursor != null;
    _set(
      SubscriptionFeedState._(
        status: more
            ? SubscriptionFeedStatus.loadingMore
            : SubscriptionFeedStatus.loading,
        items: _state.items,
      ),
    );
    try {
      final page = await _fetch(scope, cursor, cancel);
      if (!_current(scope, cancel)) return false;
      final next = page.nextCursor;
      if (page.items.length > pageLimit ||
          (next != null &&
              (next.isEmpty ||
                  next.length > cursorLimit ||
                  next == cursor ||
                  _nextValues.contains(next)))) {
        throw const FormatException('Invalid subscription feed page');
      }
      final seen = Map.of(_targets);
      final rows = [..._state.items];
      var clipped = false;
      for (final item in page.items) {
        final target = item.target;
        if (!_valid(target) ||
            !item.createdAt.isUtc ||
            item.title.length > 512 ||
            item.excerpt.length > 2048) {
          throw const FormatException('Invalid subscription feed item');
        }
        final key = (target.kind, target.id);
        final previous = seen[key];
        if (previous != null && previous != target) {
          throw const FormatException('Subscription feed target changed');
        }
        if (previous == null) {
          seen[key] = target;
          if (_locallyVisible(scope, target)) {
            if (rows.length < windowLimit) {
              rows.add(item);
            } else {
              clipped = true;
            }
          }
        }
      }
      _targets
        ..clear()
        ..addAll(seen);
      if (next != null) _nextValues.add(next);
      final full =
          clipped ||
          (next != null &&
              (rows.length >= windowLimit || _nextValues.length >= pageBudget));
      _cursor = full ? null : next;
      _set(
        SubscriptionFeedState._(
          status: SubscriptionFeedStatus.ready,
          items: List.unmodifiable(rows),
          hasMore: _cursor != null,
          windowFull: full,
        ),
      );
      return true;
    } on SubscriptionFeedAccessLost {
      if (_current(scope, cancel)) _loseScope();
      return false;
    } on Object {
      if (!_current(scope, cancel)) return false;
      _set(
        SubscriptionFeedState._(
          status: more
              ? SubscriptionFeedStatus.failedMore
              : SubscriptionFeedStatus.failedInitial,
          items: _state.items,
        ),
      );
      return false;
    } finally {
      if (identical(_request, cancel)) _request = null;
    }
  }

  bool _eligible(SubscriptionFeedScope scope) =>
      !_disposed &&
      identical(scope, _scope) &&
      identical(scope.owner, _owner()) &&
      _viewAllowed(scope);

  bool _current(
    SubscriptionFeedScope scope,
    SubscriptionFeedCancellation cancel,
  ) {
    if (!identical(_request, cancel) || cancel.requested) return false;
    if (!_eligible(scope)) {
      recheckAccess();
      return false;
    }
    return true;
  }

  static bool _valid(SubscriptionFeedTarget target) {
    if (!_uuid.hasMatch(target.id)) return false;
    return switch (target.kind) {
      SubscriptionFeedKind.listing => target.pageId == null,
      SubscriptionFeedKind.pagePublication || SubscriptionFeedKind.pagePoll =>
        target.pageId != null && _uuid.hasMatch(target.pageId!),
    };
  }

  bool _contains(SubscriptionFeedItem item) =>
      _state.items.any((v) => identical(v, item));

  void _loseScope() {
    _scope = null;
    _clear();
  }

  void _clear() {
    final request = _request;
    final opening = _opening;
    _request = null;
    _opening = null;
    request?._cancel();
    opening?._cancel();
    _cursor = null;
    _targets.clear();
    _nextValues.clear();
    _set(const SubscriptionFeedState._());
  }

  void _set(SubscriptionFeedState next) {
    _state = next;
    if (!_disposed) _changes.add(null);
  }
}

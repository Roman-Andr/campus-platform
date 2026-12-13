import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_session.dart';
import '../../core/design_system/foundations/tokens.dart';
import '../../core/l10n/l10n.dart';
import '../../core/router/app_router.dart';
import 'subscription_feed_api.dart';
import 'subscription_feed_pager.dart';

/// A private, ephemeral route reached from My Subscriptions, not a default tab.
class SubscriptionFeedScreen extends ConsumerStatefulWidget {
  const SubscriptionFeedScreen({super.key});

  @override
  ConsumerState<SubscriptionFeedScreen> createState() =>
      _SubscriptionFeedScreenState();
}

class _SubscriptionFeedScreenState
    extends ConsumerState<SubscriptionFeedScreen> {
  late final SubscriptionFeedPager _pager;
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<Object?> _identityEvents;
  late final AppLifecycleListener _lifecycle;
  ModalRoute<dynamic>? _route;
  SubscriptionFeedScope? _scope;
  bool _foreground = true;

  bool get _visible => mounted && _foreground && _route?.isCurrent == true;

  Object? get _owner =>
      mounted ? ref.read(authStorageProvider).current?.sessionIdentity : null;

  @override
  void initState() {
    super.initState();
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    final api = SubscriptionFeedApi(
      ref.read(campusApiProvider).subscriptionFeed,
    );
    _pager = SubscriptionFeedPager(
      fetch: api.fetch,
      authorizeOpen: api.authorize,
      currentOwner: () => _owner,
      viewAllowed: (scope) =>
          _visible &&
          identical(_scope, scope) &&
          ref.read(authStatusProvider).value ==
              AuthenticationStatus.authenticated,
      locallyVisible: (_, _) => _visible,
    );
    _updates = _pager.changes.listen((_) {
      if (mounted) setState(() {});
    });
    _identityEvents = ref
        .read(authStorageProvider)
        .sessionIdentityChanges
        .listen((identity) {
          if (!mounted) return;
          if (!identical(_scope?.owner, identity)) _clear();
        });
    ref.listenManual(authStatusProvider, (_, next) {
      if (next.value != AuthenticationStatus.authenticated) _clear();
      if (mounted) setState(() {});
    });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        if (!_foreground) _clear();
        if (mounted) setState(() {});
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible) unawaited(_refresh());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (ModalRoute.isCurrentOf(context) == false) _clear();
  }

  Future<void> _refresh() async {
    final owner = _owner;
    if (!_visible ||
        owner == null ||
        ref.read(authStatusProvider).value !=
            AuthenticationStatus.authenticated) {
      _clear();
      return;
    }
    if (!identical(_scope?.owner, owner)) {
      _scope = SubscriptionFeedScope(owner);
      _pager.bind(_scope);
    }
    await _pager.refresh();
  }

  Future<void> _open(SubscriptionFeedItem item) async {
    final scope = _scope;
    if (!_visible || scope == null) return;
    final route = await _pager.resolveOpen(item);
    if (!mounted ||
        !_visible ||
        !identical(scope, _scope) ||
        !identical(scope.owner, _owner) ||
        route == null) {
      return;
    }
    final path = switch (route.kind) {
      SubscriptionFeedRouteKind.listing =>
        '/listings/${Uri.encodeComponent(route.id)}',
      SubscriptionFeedRouteKind.page => AppRoutes.communityPageOf(route.id),
    };
    await context.push(path);
  }

  void _clear() {
    _scope = null;
    _pager.bind(null);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_updates.cancel());
    unawaited(_identityEvents.cancel());
    _pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = _pager.state;
    return Scaffold(
      appBar: AppBar(title: Text(l.subscriptionFeedTitle)),
      body: switch (state.status) {
        SubscriptionFeedStatus.loading => const Center(
          child: CircularProgressIndicator(),
        ),
        SubscriptionFeedStatus.idle => Center(
          child: TextButton(
            onPressed: _refresh,
            child: Text(l.subscriptionFeedReload),
          ),
        ),
        _ => RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(CampusSpace.sm),
            children: [
              if (state.status == SubscriptionFeedStatus.failedInitial ||
                  state.status == SubscriptionFeedStatus.failedMore)
                ListTile(
                  title: Text(l.subscriptionFeedLoadFailed),
                  trailing: TextButton(
                    onPressed: () => unawaited(_pager.retry()),
                    child: Text(l.subscriptionFeedReload),
                  ),
                )
              else if (state.items.isEmpty)
                ListTile(title: Text(l.subscriptionFeedEmpty)),
              for (final item in state.items)
                ListTile(
                  key: ValueKey(item.target),
                  title: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    item.excerpt,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    onPressed: () => unawaited(_open(item)),
                    child: Text(
                      item.target.kind == SubscriptionFeedKind.listing
                          ? l.subscriptionFeedOpenListing
                          : l.subscriptionFeedOpenPage,
                    ),
                  ),
                ),
              if (state.status == SubscriptionFeedStatus.loadingMore)
                const LinearProgressIndicator()
              else if (state.hasMore &&
                  state.status == SubscriptionFeedStatus.ready)
                TextButton(
                  onPressed: () => unawaited(_pager.loadMore()),
                  child: Text(l.subscriptionFeedMore),
                ),
              if (state.windowFull)
                ListTile(title: Text(l.subscriptionFeedWindow)),
            ],
          ),
        ),
      },
    );
  }
}

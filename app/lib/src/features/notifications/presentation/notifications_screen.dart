import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/notification_route.dart';
import '../../../core/time/city_time.dart';
import '../../profile/application/my_profile.dart';
import '../application/notifications.dart';
import '../domain/notification_feed.dart';
import 'notification_row.dart';

/// The in-app notification centre (ТЗ п. 5.1.1, модуль 7).
///
/// Newest first, newest pages on scroll and a pull-to-refresh; realtime only
/// wakes the screen up, every change is reloaded from the API.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({this.notificationId, super.key});

  final String? notificationId;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  late final NotificationsFeed _feed;
  Object? _refreshError;
  Object? _pageError;
  ({NotificationOutput item, Object error})? _readFailure;
  bool _reading = false;
  bool _loadingMore = false;
  CancelToken? _linkRequest;

  @override
  void initState() {
    super.initState();
    _feed = ref.read(notificationsFeedProvider.notifier);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_feed.watchRealtime());
    _resolveDeepLink();
  }

  @override
  void didUpdateWidget(NotificationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.notificationId != oldWidget.notificationId) _resolveDeepLink();
  }

  void _resolveDeepLink() {
    _linkRequest?.cancel();
    final id = widget.notificationId;
    if (id == null) return;
    final request = _linkRequest = CancelToken();
    unawaited(_openDeepLink(id, request));
  }

  Future<void> _openDeepLink(String id, CancelToken request) async {
    try {
      final item = await ref
          .read(campusApiProvider)
          .notifications
          .getNotification(notificationId: id, cancelToken: request);
      if (!mounted || request.isCancelled) return;
      final route = notificationRoute(item.type, item.params);
      if (route == null) return;
      if (!item.read) unawaited(_markRead(item));
      context.go(route);
    } on DioException {
      // Leave the user in the inbox if this link is unavailable.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _linkRequest?.cancel();
    unawaited(_feed.unwatchRealtime());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The other device may have marked notifications read: realtime only
    // tells about new records, so the inbox reloads when it becomes visible.
    if (state == AppLifecycleState.resumed) unawaited(_feed.reconcile());
  }

  void _onScroll() {
    if (_pageError != null ||
        _scroll.position.extentAfter > CampusGeometry.target * 5) {
      return;
    }
    unawaited(_loadMore());
  }

  Future<void> _loadMore() async {
    if (_loadingMore ||
        ref.read(notificationsFeedProvider).value?.nextPage == null) {
      return;
    }
    setState(() {
      _loadingMore = true;
      _pageError = null;
    });
    try {
      await _feed.more();
    } on Object catch (error) {
      if (mounted) setState(() => _pageError = error);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _refresh() async {
    setState(() => _refreshError = null);
    try {
      await _feed.refresh();
      if (mounted) setState(() => _pageError = null);
    } on Object catch (error) {
      if (mounted) setState(() => _refreshError = error);
    }
  }

  Future<void> _markRead(NotificationOutput notification) async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _readFailure = null;
    });
    try {
      await _feed.markRead(notification);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _readFailure = (item: notification, error: error));
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _open(NotificationOutput notification, String route) {
    if (!notification.read) unawaited(_markRead(notification));
    unawaited(context.push(route));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final feed = ref.watch(notificationsFeedProvider);
    final value = feed.value;
    final newest = value?.items.firstOrNull;
    final readFailure = _readFailure;
    final titleStyle = Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.w700);
    final title = Text(l10n.notificationsTitle, style: titleStyle);
    final titleFitsToolbar = _titleFitsToolbar(
      context,
      l10n.notificationsTitle,
      titleStyle,
    );
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: titleFitsToolbar ? title : null,
        actions: [
          IconButton(
            tooltip: l10n.notificationSettingsTitle,
            onPressed: () => context.push(AppRoutes.notificationSettings),
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            key: const Key('notifications-mark-all-read'),
            tooltip: _reading
                ? l10n.notificationsReading
                : l10n.notificationsMarkAllRead,
            onPressed: _reading || newest == null || value!.unreadCount == 0
                ? null
                : () => unawaited(_markRead(newest)),
            icon: Icon(_reading ? Icons.hourglass_top : Icons.done_all),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!titleFitsToolbar)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CampusSpace.md,
                      vertical: CampusSpace.sm,
                    ),
                    child: Semantics(header: true, child: title),
                  ),
                Expanded(
                  child: switch (feed) {
                    AsyncValue(value: final feed?) => _Inbox(
                      feed: feed,
                      user: user,
                      scroll: _scroll,
                      reading: _reading,
                      loadingMore: _loadingMore,
                      pageError: _pageError,
                      onRefresh: _refresh,
                      onLoadMore: () => unawaited(_loadMore()),
                      onOpen: _open,
                      notices: [
                        if (_refreshError case final error?)
                          _InboxFailure(
                            message: l10n.notificationsRefreshFailed(
                              apiFailureMessage(l10n, error),
                            ),
                            onRetry: () => unawaited(_refresh()),
                          ),
                        if (readFailure != null)
                          _InboxFailure(
                            message: l10n.notificationsReadFailed(
                              apiFailureMessage(l10n, readFailure.error),
                            ),
                            onRetry: () =>
                                unawaited(_markRead(readFailure.item)),
                          ),
                      ],
                    ),
                    AsyncValue(:final error?) => ListView(
                      children: [
                        StatePanel(
                          title: l10n.notificationsLoadFailed,
                          description: apiFailureMessage(l10n, error),
                          icon: Icons.error_outline,
                          action: FilledButton.tonal(
                            onPressed: () =>
                                ref.invalidate(notificationsFeedProvider),
                            child: Text(l10n.errorRetry),
                          ),
                        ),
                      ],
                    ),
                    _ => const Center(
                      key: Key('notifications-loading'),
                      child: CircularProgressIndicator(),
                    ),
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _titleFitsToolbar(BuildContext context, String title, TextStyle? style) {
    final media = MediaQuery.of(context);
    final painter = TextPainter(
      text: TextSpan(text: title, style: style),
      textDirection: Directionality.of(context),
      textScaler: media.textScaler,
    )..layout();
    // Leave room for the Back button, both inbox actions and title spacing.
    final availableWidth =
        media.size.width -
        media.padding.horizontal -
        kToolbarHeight -
        2 * (CampusGeometry.target + CampusSpace.md);
    final fits =
        painter.width <= availableWidth && painter.height <= kToolbarHeight;
    painter.dispose();
    return fits;
  }
}

class _Inbox extends StatelessWidget {
  const _Inbox({
    required this.feed,
    required this.user,
    required this.scroll,
    required this.reading,
    required this.loadingMore,
    required this.pageError,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onOpen,
    required this.notices,
  });

  final NotificationFeedState feed;
  final UserOutput? user;
  final ScrollController scroll;
  final bool reading;
  final bool loadingMore;
  final Object? pageError;
  final Future<void> Function() onRefresh;
  final VoidCallback onLoadMore;
  final void Function(NotificationOutput, String) onOpen;
  final List<Widget> notices;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final language = Localizations.localeOf(context).languageCode;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const Key('notifications-list'),
        controller: scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: CampusSpace.page.copyWith(top: 0),
            sliver: SliverMainAxisGroup(
              slivers: [
                for (final notice in notices)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                      child: notice,
                    ),
                  ),
                if (feed.items.isEmpty)
                  SliverToBoxAdapter(
                    child: StatePanel(
                      key: const Key('notifications-empty'),
                      title: l10n.notificationsEmpty,
                      description: l10n.notificationsEmptyDescription,
                      icon: Icons.notifications_none,
                    ),
                  ),
                SliverList.builder(
                  itemCount: feed.items.length,
                  itemBuilder: (context, index) {
                    final item = feed.items[index];
                    final route = notificationRoute(item.type, item.params);
                    final message = notificationText(item, language);
                    final (category, icon, action) = _kind(l10n, item, route);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (index == 0 ||
                              feed.items[index - 1].read != item.read)
                            Padding(
                              padding: EdgeInsets.only(
                                top: index == 0 ? CampusSpace.sm : 0,
                                bottom: CampusSpace.sm,
                              ),
                              child: Semantics(
                                header: true,
                                child: Text(
                                  item.read
                                      ? l10n.notificationsEarlier
                                      : l10n.notificationsUnreadCount(
                                          feed.unreadCount,
                                        ),
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                            ),
                          NotificationRow(
                            key: ValueKey('notification-${item.id}'),
                            category: category,
                            icon: icon,
                            message: message.isEmpty ? null : message,
                            time: notificationTime(item, user, l10n),
                            unread: !item.read,
                            important: _isImportant(item.type),
                            eventCount: item.eventCount,
                            detail: switch (item.type) {
                              _ when route == null =>
                                l10n.notificationsNoScreen,
                              'listing.offer_expired' => l10n.offerUnavailable,
                              _ => null,
                            },
                            action: action,
                            onOpen: route == null || (reading && !item.read)
                                ? null
                                : () => onOpen(item, route),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                if (feed.nextPage != null)
                  SliverToBoxAdapter(
                    child: switch (pageError) {
                      final error? => _InboxFailure(
                        message: apiFailureMessage(l10n, error),
                        onRetry: onLoadMore,
                      ),
                      _ => Center(
                        child: BusyAction(
                          label: l10n.notificationsLoadEarlier,
                          busy: loadingMore,
                          onPressed: onLoadMore,
                        ),
                      ),
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InboxFailure extends StatelessWidget {
  const _InboxFailure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => InlineNotice(
    message: message,
    tone: NoticeTone.error,
    action: TextButton(
      onPressed: onRetry,
      child: Text(context.l10n.errorRetry),
    ),
  );
}

// The inbox payload has no priority flag. These types are always important
// at delivery. Event-specific delivery overrides cannot be inferred here.
bool _isImportant(String type) => switch (type) {
  'listing.offer' ||
  'listing.meeting.reminder' ||
  'listing.purchase.payment' ||
  'moderation.decided' ||
  'moderation.hidden' ||
  'identity.affiliation_revoked' => true,
  _ => false,
};

(String, IconData, String?) _kind(
  AppLocalizations l10n,
  NotificationOutput item,
  String? route,
) => switch (item.type) {
  'reputation.badge_awarded' => (
    l10n.notificationTypeBadgeAwarded,
    Icons.emoji_events_outlined,
    l10n.profileTitle,
  ),
  'message.received' => (
    l10n.notificationsCategoryChat,
    Icons.chat_bubble_outline,
    route == null ? null : l10n.notificationsOpenChat,
  ),
  'booking.offer' || 'booking.reminder' || 'booking.changed' => (
    l10n.bookingResources,
    Icons.event_available_outlined,
    route == null
        ? null
        : item.type == 'booking.reminder'
        ? l10n.bookingMine
        : l10n.bookingOpenResource,
  ),
  'listing.offer' || 'listing.offer_expired' => (
    l10n.notificationsCategoryOffers,
    Icons.local_offer_outlined,
    route == null
        ? null
        : item.type == 'listing.offer'
        ? l10n.notificationsOpenOffer
        : l10n.offerOpenListing,
  ),
  _ when item.type.startsWith('listing.meeting.') => (
    l10n.notificationsCategoryMeetings,
    Icons.event_outlined,
    route == null
        ? null
        : route.endsWith('/meeting')
        ? l10n.notificationsOpenMeeting
        : l10n.offerOpenListing,
  ),
  'forum.topic_reply' || 'forum.comment_reply' => (
    l10n.forumTitle,
    Icons.forum_outlined,
    route == null ? null : l10n.forumTitle,
  ),
  'listing.saved_search' => (
    l10n.savedSearchesTitle,
    Icons.bookmark_border,
    route == null ? null : l10n.savedSearchOpen,
  ),
  'page.published' => (
    l10n.notificationTypePagePublication,
    Icons.subscriptions_outlined,
    route == null ? null : l10n.notificationOpenPage,
  ),
  _ when item.type.startsWith('listing.') => (
    l10n.notificationsCategoryListings,
    Icons.inventory_2_outlined,
    route == null
        ? null
        : route.contains('/interactions/')
        ? l10n.notificationsOpenInteraction
        : l10n.offerOpenListing,
  ),
  'moderation.decided' || 'moderation.hidden'
      when route != null && route.startsWith(AppRoutes.appeals) =>
    (
      l10n.notificationTypeModeration,
      Icons.gavel_outlined,
      item.params['appeal_id'] == null
          ? l10n.appealOriginalDecision
          : l10n.appealView,
    ),
  _ => (l10n.notificationsCategoryOther, Icons.notifications_outlined, null),
};

/// The moment of [notification] in the city zone of the user (ТЗ #44).
///
/// Without a city, e.g. before the profile is filled in, the device zone is
/// the best available and needs no city annotation.
String notificationTime(
  NotificationOutput notification,
  UserOutput? user,
  AppLocalizations l10n,
) {
  final timezone = user?.cityTimezone;
  if (timezone == null) {
    return DateFormat.yMd(l10n.localeName)
        .add_Hm()
        .format(notification.occurredAt.toLocal());
  }
  return formatCityTime(
    notification.occurredAt,
    timezone: timezone,
    city: timezone,
    l10n: l10n,
    includeDate: true,
  );
}

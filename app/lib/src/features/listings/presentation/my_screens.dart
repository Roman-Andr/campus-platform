import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../communities/club_listing_tag.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/offline_qr_entry.dart';
import '../../qr/presentation/qr_summary.dart';
import '../application/listings.dart';
import '../application/my_listings.dart';
import '../application/no_meeting.dart';
import '../application/waitlist.dart';
import '../domain/feed.dart';
import '../domain/help.dart';
import '../domain/loan.dart';
import '../domain/lost_and_found.dart';
import '../domain/purchase.dart';
import '../domain/skills.dart';
import 'components/discovery_listing_card.dart';
import 'components/discovery_pagination.dart';
import 'components/task_card.dart';
import 'interaction_timeline_screen.dart';
import 'interaction_widgets.dart';
import 'lesson_widgets.dart';
import 'listing_photos.dart';
import 'listings_screens.dart';
import 'loan_widgets.dart';
import 'local_drafts_list.dart';
import 'meeting_screen.dart';
import 'no_meeting_screen.dart';
import 'no_show_screen.dart';
import 'view_data/task_priority.dart';
import 'waitlist_widgets.dart';

export 'status_labels.dart' show listingKindName;

String mySectionName(AppLocalizations l, MySection section) =>
    switch (section) {
      MySection.drafts => l.mySectionDrafts,
      MySection.active => l.mySectionActive,
      MySection.busy => l.mySectionBusy,
      MySection.archive => l.listingsArchive,
    };

/// The activity branch keeps the selected tab and filters on shell switches.
class MyListingsScreen extends StatefulWidget {
  const MyListingsScreen({this.showOwn = false, super.key});

  final bool showOwn;

  @override
  State<MyListingsScreen> createState() => _MyListingsScreenState();
}

enum _ActivityTab { participation, own, queue }

enum ParticipationFilter { all, active, archive }

class _MyListingsScreenState extends State<MyListingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  var _active = _ActivityTab.participation;
  var _ownSection = MySection.active;
  var _participation = ParticipationFilter.all;
  var _queueArchive = false;

  @override
  void initState() {
    super.initState();
    if (widget.showOwn) _active = _ActivityTab.own;
    _tabs = TabController(
      length: _ActivityTab.values.length,
      initialIndex: _active.index,
      vsync: this,
    )..addListener(_updateTab);
  }

  void _updateTab() {
    final selected = _ActivityTab.values[_tabs.index];
    if (_active != selected) setState(() => _active = selected);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = [l.listingsReservations, l.listingsOwn, l.listingsQueue];
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: CampusSpace.page,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            l.shellTasks,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                      ),
                      const OfflineQrSavedButton(),
                    ],
                  ),
                  const SizedBox(height: CampusSpace.sm),
                  Wrap(
                    spacing: CampusSpace.sm,
                    children: [
                      for (final tab in _ActivityTab.values)
                        ChoiceChip(
                          key: ValueKey('activity-tab-${tab.name}'),
                          label: Text(labels[tab.index]),
                          selected: tab == _active,
                          onSelected: (_) => _tabs.animateTo(
                            tab.index,
                            duration: CampusMotion.duration(
                              context,
                              CampusMotion.content,
                            ),
                            curve: CampusMotion.curve,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                physics: CampusMotion.reduced(context)
                    ? const NeverScrollableScrollPhysics()
                    : null,
                children: [
                  ParticipationTab(
                    filter: _participation,
                    onFilter: (value) => setState(() => _participation = value),
                  ),
                  OwnListingsTab(
                    section: _ownSection,
                    onFilter: (value) => setState(() => _ownSection = value),
                  ),
                  WaitlistTab(
                    archived: _queueArchive,
                    onFilter: (value) => setState(() => _queueArchive = value),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class OwnListingsTab extends ConsumerWidget {
  const OwnListingsTab({
    required this.section,
    required this.onFilter,
    super.key,
  });

  final MySection section;
  final ValueChanged<MySection> onFilter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = myListingsProvider(section);
    final me = ref.watch(myProfileProvider).value?.id;
    return PagedSnapshot(
      key: ValueKey(section),
      scrollKey: PageStorageKey(section),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              for (final value in MySection.values)
                ChoiceChip(
                  key: Key('my-section-${value.name}'),
                  label: Text(mySectionName(l, value)),
                  selected: section == value,
                  onSelected: (_) => onFilter(value),
                ),
            ],
          ),
          if (section == MySection.drafts) const LocalDraftsList(),
        ],
      ),
      snapshot: ref.watch(provider),
      cacheArea: 'my:listings/${section.name}',
      rows: (page) => [
        for (final item in page.items)
          TaskCard(
            key: ValueKey(item.id),
            data: TaskCardData(
              title: listingDisplayTitle(l, item),
              detail: listingKindName(l, item.kind),
              status: StatusViewData(label: listingStatusLabel(l, item.status)),
            ),
            leading: ListingThumbnail(listing: item),
            onOpen: () => context.push('/listings/${item.id}'),
            actions: item.authorId == me
                ? Wrap(
                    spacing: CampusSpace.sm,
                    children: [
                      if (item.status == ListingStatus.draft ||
                          item.status == ListingStatus.expired)
                        ListingOwnerActions(item: item),
                      if (item.kind != 'publication' &&
                          item.status != ListingStatus.hidden &&
                          (section != MySection.archive ||
                              item.status == ListingStatus.expired))
                        ClubListingTagButton(item: item),
                    ],
                  )
                : null,
          ),
      ],
      hasMore: (page) => page.nextPage != null,
      more: () => ref.read(provider.notifier).more(),
      reload: () => ref.invalidate(provider),
    );
  }
}

class ParticipationTab extends ConsumerStatefulWidget {
  const ParticipationTab({
    required this.filter,
    required this.onFilter,
    super.key,
  });

  final ParticipationFilter filter;
  final ValueChanged<ParticipationFilter> onFilter;

  @override
  ConsumerState<ParticipationTab> createState() => _ParticipationTabState();
}

class _ParticipationTabState extends ConsumerState<ParticipationTab>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final now = clock.now();
    final participation = ref.watch(myParticipationProvider);
    final showActive = widget.filter != ParticipationFilter.archive;
    final showArchive = widget.filter != ParticipationFilter.active;
    final queue = showActive ? ref.watch(myWaitlistProvider) : null;
    final queueSnapshot = queue?.value;
    final offer = nextPlaceOffer(queueSnapshot?.page.items ?? const [], now);
    final items = participation.value?.page.items ?? const [];
    final rows = showActive
        ? orderedParticipation(items, now, archived: false)
        : const <({ParticipationOutput item, TaskDeadline? deadline})>[];
    final archived = showArchive
        ? items.where(isArchivedParticipation)
        : const <ParticipationOutput>[];
    final featured =
        offer == null && rows.isNotEmpty && rows.first.deadline != null
        ? rows.first.item.id
        : null;
    final nextChange = [
      ?offer?.offerExpiresAt,
      for (final row in rows)
        if (row.deadline?.at case final at? when at.isAfter(now)) at,
    ]..sort();
    _timer?.cancel();
    if (TickerMode.valuesOf(context).enabled && nextChange.isNotEmpty) {
      _timer = Timer(nextChange.first.difference(now), () => setState(() {}));
    }
    final queueError = queue?.error;
    return PagedSnapshot(
      key: ValueKey(widget.filter),
      scrollKey: PageStorageKey(widget.filter),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: CampusSpace.sm,
            children: [
              for (final filter in ParticipationFilter.values)
                ChoiceChip(
                  key: ValueKey('participation-${filter.name}'),
                  label: Text(switch (filter) {
                    ParticipationFilter.all => l.activityAll,
                    ParticipationFilter.active => l.mySectionActive,
                    ParticipationFilter.archive => l.listingsArchive,
                  }),
                  selected: widget.filter == filter,
                  onSelected: (_) => widget.onFilter(filter),
                ),
            ],
          ),
          if (queueError != null)
            InlineNotice(
              message: l.activityQueueError,
              tone: NoticeTone.error,
              action: TextButton(
                onPressed: () => ref.invalidate(myWaitlistProvider),
                child: Text(l.errorRetry),
              ),
            ),
          if (offer != null) ...[
            SectionHeading(title: l.activityNext),
            if (queueSnapshot!.offline) InlineNotice(message: l.savedCopy),
            _FeaturedOffer(entry: offer),
          ],
        ],
      ),
      snapshot: participation,
      cacheArea: 'my:participation',
      empty: l.activityParticipationEmpty,
      rows: (_) => [
        for (final row in rows) ...[
          if (row.item.id == featured) SectionHeading(title: l.activityNext),
          ParticipationTile(
            key: ValueKey(row.item.id),
            item: row.item,
            deadline: row.deadline,
          ),
        ],
        if (archived.isNotEmpty && widget.filter == ParticipationFilter.all)
          SectionHeading(title: l.listingsArchive),
        for (final item in archived)
          ParticipationTile(key: ValueKey(item.id), item: item),
      ],
      hasMore: (page) => page.nextPage != null,
      more: () => ref.read(myParticipationProvider.notifier).more(),
      reload: () {
        ref.invalidate(myParticipationProvider);
        if (showActive) ref.invalidate(myWaitlistProvider);
      },
    );
  }
}

class _FeaturedOffer extends ConsumerWidget {
  const _FeaturedOffer({required this.entry});

  final WaitlistEntryOutput entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final listing = ref.watch(listingProvider(entry.listingId)).value;
    final expires = entry.offerExpiresAt;
    final detail = listing != null && expires != null
        ? l.activityOfferBy(
            formatCityTime(
              expires,
              timezone: listing.cityTimezone,
              city: listing.cityTimezone,
              l10n: l,
              includeDate: true,
            ),
          )
        : l.activityOfferHint;
    return TaskCard(
      key: const Key('activity-featured-offer'),
      data: TaskCardData(
        title: listing?.title ?? l.offerTitle,
        detail: detail,
        status: StatusViewData(label: l.offerOffered, tone: NoticeTone.warning),
      ),
      leading: const Icon(Icons.local_offer_outlined),
      onOpen: () => context.push(
        AppRoutes.placeOfferOf(
          entry.listingId,
          entryId: entry.id,
          revision: entry.offerRevision,
        ),
      ),
    );
  }
}

class WaitlistTab extends ConsumerWidget {
  const WaitlistTab({
    required this.archived,
    required this.onFilter,
    super.key,
  });

  final bool archived;
  final ValueChanged<bool> onFilter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return PagedSnapshot(
      key: ValueKey(archived),
      scrollKey: PageStorageKey(archived ? 'queue-archive' : 'queue-active'),
      header: Wrap(
        spacing: CampusSpace.sm,
        children: [
          ChoiceChip(
            key: const Key('queue-active'),
            label: Text(l.mySectionActive),
            selected: !archived,
            onSelected: (_) => onFilter(false),
          ),
          ChoiceChip(
            key: const Key('queue-archive'),
            label: Text(l.listingsArchive),
            selected: archived,
            onSelected: (_) => onFilter(true),
          ),
        ],
      ),
      snapshot: ref.watch(myWaitlistProvider),
      cacheArea: 'my:waitlist',
      empty: archived ? l.activityQueueArchiveEmpty : l.waitlistEmpty,
      rows: (page) {
        if (archived) {
          return [
            for (final item in page.items)
              if (item.status is WaitlistStatusKnown &&
                  !waitlistIsActive(item.status))
                WaitlistEntryTile(key: ValueKey(item.id), entry: item),
          ];
        }
        final offers = page.items.where(
          (item) => item.status == WaitlistStatus.offered,
        );
        final queues = page.items.where(
          (item) =>
              item.status == WaitlistStatus.waiting ||
              item.status is WaitlistStatusUnknown,
        );
        return [
          if (offers.isNotEmpty) SectionHeading(title: l.offerSection),
          for (final item in offers)
            WaitlistEntryTile(key: ValueKey(item.id), entry: item),
          if (queues.isNotEmpty) SectionHeading(title: l.waitlistSection),
          for (final item in queues)
            WaitlistEntryTile(key: ValueKey(item.id), entry: item),
        ];
      },
      hasMore: (page) => page.nextPage != null,
      more: () => ref.read(myWaitlistProvider.notifier).more(),
      reload: () => ref.invalidate(myWaitlistProvider),
    );
  }
}

/// Own interaction with its listing, status, scenario stage and the
/// participant's cancellation; the listing summary comes with the row, so
/// it is shown offline too.
class ParticipationTile extends ConsumerWidget {
  const ParticipationTile({required this.item, this.deadline, super.key});
  final ParticipationOutput item;
  final TaskDeadline? deadline;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final stage = item.stage;
    final purchase = item.listing.kind == purchaseKind;
    final loan = item.listing.kind == loanKind;
    final interaction = asInteraction(item);
    final timezone = item.listing.cityTimezone;
    final detail = [
      listingKindName(l, item.listing.kind),
      if (stage != null)
        purchase
            ? purchaseStageLabel(l, purchaseStageValue(stage))
            : loan
            ? l.loanStepIssued
            : l.participationStage(stage),
    ].join(' · ');
    final path = interactionTimelinePath(item.listingId, item.id);
    return TaskCard(
      data: TaskCardData(
        title: lostAndFoundTitle(
          l,
          item.listing.title,
          item.listing.lostAndFoundDetails,
        ),
        detail: detail,
        status: StatusViewData(
          label:
              interaction.status == InteractionStatus.completed &&
                  interactionWithoutMeeting(interaction)
              ? l.noMeetingCompletedStatus
              : currentInteractionStatusLabel(l, ref, interaction),
        ),
      ),
      leading: const Icon(Icons.task_alt),
      onOpen: () => context.push(path, extra: interaction.participantName),
      actions: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (deadline case final due?)
            DeadlineBanner(message: _deadlineLabel(l, due, timezone)),
          if (item.offerDescription case final description?)
            Text(l.exchangeOfferMine(description)),
          if (item.status == InteractionStatus.cancelled ||
              item.status == InteractionStatus.rejected)
            InteractionStatusText(item: interaction, showStatus: false),
          MeetingSummary(
            item: interaction,
            timezone: item.listing.cityTimezone,
            city: item.listing.cityTimezone,
          ),
          NoMeetingSummary(item: interaction, kind: item.listing.kind),
          QrConfirmationSummary(item: interaction, kind: item.listing.kind),
          NoShowSummary(
            item: interaction,
            kind: item.listing.kind,
            timezone: item.listing.cityTimezone,
            city: item.listing.cityTimezone,
          ),
          LoanSummary(
            item: interaction,
            kind: item.listing.kind,
            timezone: item.listing.cityTimezone,
            city: item.listing.cityTimezone,
          ),
          if (item.listing.kind == helpKind) ...[
            if (interaction.executor)
              Text(
                l.helpYouAreExecutor,
                key: Key('help-executor-${interaction.id}'),
              ),
            if (interaction.status == InteractionStatus.pending &&
                item.listing.status == ListingStatus.busy)
              Text(
                l.helpReserveNotice,
                key: Key('help-reserve-${interaction.id}'),
              ),
          ],
          if (item.listing.kind == skillKind)
            _SkillLessonActions(item: interaction),
          if (purchase)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                l.purchaseManageShare,
                key: Key('purchase-manage-${interaction.id}'),
              ),
            )
          else
            ParticipantCancel(item: interaction),
          TextButton(
            onPressed: () => context.push('/listings/${item.listingId}'),
            child: Text(l.offerOpenListing),
          ),
        ],
      ),
    );
  }
}

String _deadlineLabel(AppLocalizations l, TaskDeadline due, String timezone) {
  final time = formatCityTime(
    due.at,
    timezone: timezone,
    city: timezone,
    l10n: l,
    includeDate: true,
  );
  return switch (due.kind) {
    TaskDeadlineKind.meeting => l.activityMeetingAt(time),
    TaskDeadlineKind.returnLoan => l.loanReturnDue(time),
    TaskDeadlineKind.reservation => l.activityHoldUntil(time),
    TaskDeadlineKind.response => l.activityResponseBy(time),
  };
}

/// Lesson options and the repeat action of a skill row in "My participation";
/// the full listing carries the author and the time zone.
class _SkillLessonActions extends ConsumerWidget {
  const _SkillLessonActions({required this.item});

  final InteractionOutput item;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(listingProvider(item.listingId))
      .when(
        loading: () => const SizedBox.shrink(),
        error: (_, _) => const SizedBox.shrink(),
        data: (listing) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item.status == InteractionStatus.pending)
              LessonOptionsCard(item: item, listing: listing),
            LessonRepeatButton(item: item, listing: listing),
          ],
        ),
      );
}

class FavoritesScreen extends ConsumerStatefulWidget {
  const FavoritesScreen({super.key});

  @override
  ConsumerState<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends ConsumerState<FavoritesScreen> {
  FeedKind? _kind;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = favoritesProvider(kind: _kind);
    final favorites = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: Text(l.favoritesTitle)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: RefreshIndicator(
              onRefresh: () async {
                try {
                  ref.invalidate(provider);
                  await ref.read(provider.future);
                } on Object {
                  // The error view provides its own retry action.
                }
              },
              child: ListView(
                key: ValueKey(_kind),
                padding: CampusSpace.page,
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: CampusSpace.md),
                    child: CampusFilterField(
                      key: const Key('favorites-filter-kind'),
                      label: l.discoveryKind,
                      value: _kind?.apiValue ?? '',
                      options: {
                        '': l.feedFilterAllKinds,
                        for (final kind in FeedKind.values)
                          kind.apiValue: listingKindName(l, kind.apiValue),
                      },
                      onChanged: (value) =>
                          setState(() => _kind = FeedKind.fromApi(value)),
                    ),
                  ),
                  ...favorites.when(
                    loading: () => [
                      Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: l.discoveryLoading,
                        ),
                      ),
                    ],
                    error: (error, _) => [
                      StatePanel(
                        title: l.discoveryLoadFailed,
                        description: apiFailureMessage(l, error),
                        icon: Icons.error_outline,
                        action: TextButton(
                          onPressed: () => ref.invalidate(provider),
                          child: Text(l.errorRetry),
                        ),
                      ),
                    ],
                    data: (snapshot) => [
                      if (snapshot.offline)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: CampusSpace.sm,
                          ),
                          child: InlineNotice(
                            message: l.savedCopy,
                            tone: NoticeTone.warning,
                          ),
                        ),
                      if (favorites.isRefreshing)
                        LinearProgressIndicator(
                          semanticsLabel: l.discoveryLoading,
                        ),
                      if (snapshot.page.items.isEmpty && _kind != null)
                        StatePanel(
                          title: l.favoritesFilterEmpty,
                          description: l.favoritesFilterEmptyDescription,
                          icon: Icons.star_border,
                          action: TextButton(
                            onPressed: () => setState(() => _kind = null),
                            child: Text(l.feedFilterAllKinds),
                          ),
                        )
                      else if (snapshot.page.items.isEmpty)
                        StatePanel(
                          title: l.favoritesEmpty,
                          description: l.discoveryEmptyFavorites,
                          icon: Icons.star_border,
                          action: TextButton(
                            onPressed: () => context.go('/'),
                            child: Text(l.shellHome),
                          ),
                        ),
                      for (final item in snapshot.page.items)
                        if (item.available && item.listing != null)
                          DiscoveryListingCard(
                            key: ValueKey(item.listingId),
                            item: item.listing!,
                            onOpen: () =>
                                context.push('/listings/${item.listingId}'),
                            saveAction: FavoriteButton(listing: item.listing!),
                          )
                        else
                          UnavailableFavoriteTile(
                            key: ValueKey(item.listingId),
                            id: item.listingId,
                          ),
                      if (!snapshot.offline && snapshot.page.nextPage != null)
                        DiscoveryPagination(
                          loadMore: favorites.isRefreshing
                              ? null
                              : () => ref.read(provider.notifier).more(),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A bookmark whose listing was hidden, expired or left the user's area:
/// no content is shown, only the way to remove it.
class UnavailableFavoriteTile extends ConsumerWidget {
  const UnavailableFavoriteTile({required this.id, super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return Padding(
      key: Key('favorite-unavailable-$id'),
      padding: const EdgeInsets.only(bottom: CampusSpace.sm),
      child: InlineNotice(
        message: l.favoriteUnavailable,
        action: TextButton(
          onPressed: () => _toggle(context, ref, id, favorite: false),
          child: Text(l.favoriteRemove),
        ),
      ),
    );
  }
}

/// Bookmark toggle on cards and feed rows; hidden on the user's own listings.
class FavoriteButton extends ConsumerWidget {
  const FavoriteButton({
    required this.listing,
    this.bookmark = false,
    super.key,
  });
  final ListingOutput listing;
  final bool bookmark;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final me = ref.watch(myProfileProvider).value;
    if (me == null || me.id == listing.authorId) {
      return const SizedBox.shrink();
    }
    ref.watch(favoriteMarksProvider);
    final favorite = ref.read(favoriteMarksProvider.notifier).of(listing);
    return IconButton(
      key: Key('favorite-${listing.id}'),
      icon: Icon(
        bookmark
            ? (favorite ? Icons.bookmark : Icons.bookmark_border)
            : (favorite ? Icons.star : Icons.star_border),
      ),
      tooltip: favorite ? l.favoriteRemove : l.favoriteAdd,
      onPressed: () => _toggle(context, ref, listing.id, favorite: !favorite),
    );
  }
}

Future<void> _toggle(
  BuildContext context,
  WidgetRef ref,
  String id, {
  required bool favorite,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l = context.l10n;
  try {
    await ref.read(favoriteMarksProvider.notifier).set(id, favorite: favorite);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(apiFailureMessage(l, e))));
  }
}

/// A cached, paginated private list with offline, empty and error states.
class PagedSnapshot<P> extends StatefulWidget {
  const PagedSnapshot({
    required this.snapshot,
    this.cacheArea,
    required this.rows,
    required this.hasMore,
    required this.more,
    required this.reload,
    this.empty,
    required this.header,
    required this.scrollKey,
    super.key,
  });
  final AsyncValue<Snapshot<P>> snapshot;
  final String? cacheArea;
  final List<Widget> Function(P page) rows;
  final bool Function(P page) hasMore;
  final Future<void> Function() more;
  final VoidCallback reload;
  final String? empty;
  final Widget header;
  final Key scrollKey;
  @override
  State<PagedSnapshot<P>> createState() => _PagedSnapshotState<P>();
}

class _PagedSnapshotState<P> extends State<PagedSnapshot<P>> {
  bool loadingMore = false;
  String? error;

  Future<void> _more() async {
    final l = context.l10n;
    setState(() {
      loadingMore = true;
      error = null;
    });
    try {
      await widget.more();
    } catch (e) {
      if (mounted) setState(() => error = apiFailureMessage(l, e));
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final snapshot = widget.snapshot.value;
    final failure = widget.snapshot.error;
    final rows = snapshot == null ? <Widget>[] : widget.rows(snapshot.page);
    final hasMore =
        snapshot != null && !snapshot.offline && widget.hasMore(snapshot.page);
    return RefreshIndicator(
      onRefresh: () async => widget.reload(),
      child: ListView(
        key: widget.scrollKey,
        padding: CampusSpace.page,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          for (final item in [
            widget.header,
            if (snapshot?.offline ?? false)
              SavedDataNotice(
                key: const Key('my-offline'),
                area: widget.cacheArea,
              ),
            if (failure != null)
              InlineNotice(
                message: apiFailureMessage(l, failure),
                tone: NoticeTone.error,
                action: TextButton(
                  onPressed: widget.reload,
                  child: Text(l.errorRetry),
                ),
              ),
            if (widget.snapshot.isLoading) const LinearProgressIndicator(),
            if (snapshot != null && rows.isEmpty)
              InlineNotice(
                message: hasMore
                    ? l.activityEmptyPage
                    : widget.empty ?? l.listingsEmpty,
              ),
            ...rows,
            if (error != null)
              InlineNotice(message: error!, tone: NoticeTone.error),
            if (hasMore)
              BusyAction(
                label: l.listingsMore,
                busy: loadingMore,
                onPressed: _more,
              ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: CampusSpace.sm),
              child: item,
            ),
        ],
      ),
    );
  }
}

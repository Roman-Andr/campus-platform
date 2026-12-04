import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/campus_shortcuts.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../campus_search/search_results.dart';
import '../../listings/application/feed_filters.dart';
import '../../listings/application/listings.dart';
import '../../listings/domain/feed.dart';
import '../../listings/domain/saved_search.dart';
import '../../listings/presentation/components/discovery_listing_card.dart';
import '../../listings/presentation/components/discovery_pagination.dart';
import '../../listings/presentation/my_screens.dart';
import '../../listings/presentation/saved_search_actions.dart';
import '../../notifications/presentation/notifications_button.dart';
import '../../profile/application/my_profile.dart';
import '../../skill_matches/application/skill_matches.dart';
import '../../skill_matches/presentation/skill_matches_screen.dart';
import 'discovery_filters.dart';
import 'discovery_tiles.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    this.items = false,
    this.initialArea,
    this.leading,
    this.initialSelection,
    this.title,
    super.key,
  });

  final bool items;
  // The catalog route can supply a scope. A detail route in the same pane
  // leaves it unset so returning to the list preserves the user's selection.
  final Visibility? initialArea;
  final Widget? leading;
  final FeedQuery? initialSelection;
  final String? title;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late Visibility _routeArea = widget.initialArea ?? Visibility.city;
  late Visibility area = _routeArea;
  FeedFilterSelectionProvider get _filtersProvider =>
      feedFilterSelectionProvider(items: widget.items);
  NotifierProvider<FeedSearch, String> get _searchProvider =>
      discoverySearchProvider(items: widget.items);
  final scroll = ScrollController();
  final searchFocus = FocusNode();
  late FeedQuery? _selection = widget.initialSelection;
  late final search = TextEditingController(
    text: _selection == null ? ref.read(_searchProvider) : _selection!.query,
  );
  Timer? debounce;
  CampusSearchScope? _searchScope;

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final requested = widget.initialArea;
    if (requested == null || requested == _routeArea) return;
    _routeArea = requested;
    area = requested;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    searchFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _submitSearch(String value) {
    debounce?.cancel();
    final query = value.trim();
    if (_selection case final selection?) {
      if (selection.query == query) return;
      if (scroll.hasClients) scroll.jumpTo(0);
      setState(
        () => _selection = (
          filters: selection.filters,
          query: query.isEmpty ? null : query,
        ),
      );
    } else {
      if (ref.read(_searchProvider) != query && scroll.hasClients) {
        scroll.jumpTo(0);
      }
      ref.read(_searchProvider.notifier).search(query);
    }
  }

  void _apply(DiscoverySelection selection) {
    final currentFilters =
        _selection?.filters ?? ref.read(_filtersProvider).value;
    if (selection.area == area && selection.filters == currentFilters) return;
    if (selection.area != area) {
      if (affiliationKind(selection.area) != null) {
        ref.invalidate(myProfileProvider);
      }
      setState(() => area = selection.area);
    }
    if (scroll.hasClients) scroll.jumpTo(0);
    if (selection.filters != currentFilters) {
      if (_selection case final active?) {
        setState(
          () => _selection = (filters: selection.filters, query: active.query),
        );
      } else {
        unawaited(ref.read(_filtersProvider.notifier).apply(selection.filters));
      }
    }
  }

  Future<void> _openFilters(FeedFilters filters) async {
    final searchScopes =
        !widget.items && _selection == null && search.text.trim().isNotEmpty;
    final selection = await showCampusSheet<DiscoverySelection>(
      context: context,
      builder: (sheetContext) => Consumer(
        builder: (_, ref, _) {
          final categories = ref.watch(listingCategoriesProvider).value ?? [];
          final city = ref.watch(myProfileProvider).value?.cityId;
          final dormitories = city == null
              ? const <CityPlaceOut>[]
              : ref.watch(dormitoriesProvider(city)).value ?? [];
          return DiscoveryFiltersSheet(
            selection: (area: area, filters: filters),
            items: widget.items,
            searchScopes: searchScopes
                ? _searchScopeOptions(context, null, (scope) {
                    if (scope == null) return;
                    Navigator.pop(sheetContext);
                    _submitSearch(search.text);
                    _chooseSearchScope(scope);
                  })
                : null,
            categories: {for (final item in categories) item.id: item.name},
            dormitories: {for (final item in dormitories) item.id: item.name},
          );
        },
      ),
    );
    if (mounted && selection != null) _apply(selection);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query = _selection == null
        ? ref.watch(_searchProvider)
        : _selection!.query ?? '';
    final generalSearch = !widget.items && _selection == null;
    final scope = generalSearch ? _searchScope : null;
    final scopedQuery = scope == null || query.isEmpty
        ? null
        : (
            scope: scope,
            text: query,
            language: Localizations.localeOf(context).languageCode,
          );
    final filters = scope == null
        ? _selection?.filters ?? ref.watch(_filtersProvider).value
        : null;
    final showingResults =
        _selection != null ||
        widget.items ||
        scope != null ||
        query.isNotEmpty ||
        !(filters?.isEmpty ?? true);
    final profile = ref.watch(myProfileProvider);
    final kind = affiliationKind(area);
    final viewer = profile.hasError || profile.isLoading ? null : profile.value;
    final checkingArea = scope == null && kind != null && profile.isLoading;
    final limitedArea =
        scope == null && kind != null && viewer?.confirmedAreaId(kind) == null;
    final provider = listingFeedProvider(
      area,
      items: widget.items,
      selection: _selection,
    );
    final feed = scope != null || limitedArea || checkingArea
        ? null
        : ref.watch(provider);
    final online = ref.watch(networkStatusProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = CampusColors.of(context);
    final home = !showingResults;
    final compactHeader =
        home &&
        MediaQuery.sizeOf(context).width >= 380 &&
        MediaQuery.textScalerOf(context).scale(CampusSpace.md) <=
            CampusSpace.md * 1.15;
    final scopeAction = filters == null
        ? null
        : ActionChip(
            avatar: home ? null : const Icon(Icons.place_outlined),
            label: home
                ? Wrap(
                    spacing: CampusSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(discoveryAreaLabel(l, area)),
                      const ExcludeSemantics(
                        child: Icon(Icons.expand_more, size: CampusSpace.md),
                      ),
                    ],
                  )
                : Text(discoveryAreaLabel(l, area)),
            labelStyle: home
                ? theme.textTheme.labelLarge?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w600,
                  )
                : null,
            backgroundColor: home ? palette.tintedSurface : null,
            shape: home ? const StadiumBorder() : null,
            side: home ? BorderSide.none : null,
            onPressed: () => _openFilters(filters),
          );
    bool canShowListing(ListingOutput item) {
      final itemArea = affiliationKind(item.visibility);
      if (itemArea == null) return true;
      final confirmed = viewer?.confirmedAreaId(itemArea);
      if (confirmed == null) return false;
      return confirmed ==
          (itemArea == AreaKind.dormitory ? item.dormitoryId : item.facultyId);
    }

    final thingsPreview = home && feed?.hasError == false
        ? feed?.value?.items.where((item) {
            final itemKind = FeedKind.fromApi(item.kind);
            return itemFeedKinds.contains(itemKind) &&
                (item.previewUrl?.isNotEmpty ?? false) &&
                canShowListing(item);
          }).firstOrNull
        : null;

    final scaffold = Scaffold(
      backgroundColor: home ? Colors.transparent : null,
      appBar: AppBar(
        leading: widget.leading,
        automaticallyImplyLeading: _selection != null || !widget.items,
        backgroundColor: home ? Colors.transparent : null,
        foregroundColor: home ? palette.ink : null,
        scrolledUnderElevation: home ? 0 : null,
        title: LayoutBuilder(
          builder: (context, constraints) => Row(
            spacing: CampusSpace.sm,
            children: [
              Flexible(
                child: Text(
                  widget.title ??
                      (widget.items ? l.discoveryThings : l.appTitle),
                  maxLines: widget.title == null ? null : 1,
                  overflow: widget.title == null ? null : TextOverflow.ellipsis,
                  style: home
                      ? theme.textTheme.headlineMedium?.copyWith(
                          color: palette.ink,
                          fontWeight: FontWeight.w700,
                        )
                      : null,
                ),
              ),
              if (compactHeader &&
                  scopeAction != null &&
                  constraints.maxWidth >= 4 * CampusGeometry.target)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        constraints.maxWidth -
                        CampusGeometry.target -
                        CampusSpace.sm,
                  ),
                  child: scopeAction,
                ),
            ],
          ),
        ),
        actions: [
          if (scope == null)
            SavedSearchActions(
              filters: filters,
              area: area,
              items: widget.items,
              query: () => search.text.trim(),
            ),
          const NotificationsButton(),
          IconButton(
            key: const Key('home-favorites'),
            icon: const Icon(Icons.star_border),
            tooltip: l.favoritesTitle,
            onPressed: () => context.push('/favorites'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            if (scope != null) {
              if (scopedQuery != null) {
                final results = campusSearchProvider(scopedQuery);
                try {
                  ref.invalidate(results);
                  await ref.read(results.future);
                } on Object {
                  // The results view renders the error and retry action.
                }
              }
              return;
            }
            if (home && kind == null) {
              ref.invalidate(skillMatchesProvider(true));
            }
            try {
              if (kind != null) {
                ref.invalidate(myProfileProvider);
                await ref.read(myProfileProvider.future);
              }
              ref.invalidate(provider);
              if (kind == null ||
                  ref.read(myProfileProvider).value?.confirmedAreaId(kind) !=
                      null) {
                await ref.read(provider.future);
              }
            } on Object {
              // Error and retry are rendered by the feed.
            }
          },
          child: ListView(
            key: const PageStorageKey('discovery-feed'),
            controller: scroll,
            padding: EdgeInsets.fromLTRB(
              CampusSpace.md,
              home ? CampusSpace.xs : CampusSpace.md,
              CampusSpace.md,
              CampusSpace.md,
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Row(
                spacing: CampusSpace.sm,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('feed-search'),
                      controller: search,
                      focusNode: searchFocus,
                      textInputAction: TextInputAction.search,
                      onChanged: (value) {
                        debounce?.cancel();
                        debounce = Timer(
                          const Duration(milliseconds: 300),
                          () => _submitSearch(value),
                        );
                      },
                      onSubmitted: _submitSearch,
                      decoration: _searchDecoration(
                        context,
                        home: home,
                        general: scope != null,
                      ),
                    ),
                  ),
                  if (compactHeader)
                    IconButton.filledTonal(
                      key: const Key('feed-filters-open'),
                      tooltip: l.discoveryFilters,
                      icon: const Icon(Icons.tune),
                      style: IconButton.styleFrom(
                        backgroundColor: palette.tintedSurface,
                        foregroundColor: palette.ink,
                      ),
                      onPressed: filters == null
                          ? null
                          : () => _openFilters(filters),
                    ),
                ],
              ),
              if (scope != null)
                _searchScopeOptions(context, scope, _chooseSearchScope),
              if (scopedQuery != null)
                CampusSearchResultsView(
                  key: ValueKey(scopedQuery),
                  query: scopedQuery,
                ),
              if (filters != null && !compactHeader)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
                  child: Wrap(
                    spacing: CampusSpace.sm,
                    runSpacing: CampusSpace.xs,
                    children: [
                      ?scopeAction,
                      ActionChip(
                        key: const Key('feed-filters-open'),
                        avatar: Icon(
                          filters.isEmpty ? Icons.tune : Icons.filter_alt,
                        ),
                        label: Text(l.discoveryFilters),
                        onPressed: () => _openFilters(filters),
                      ),
                      if (filters.kind case final kind?)
                        InputChip(
                          label: Text(listingKindName(l, kind.apiValue)),
                          onDeleted: () => _apply((
                            area: area,
                            filters: filters.withKind(null),
                          )),
                        ),
                      if (!filters.isEmpty)
                        TextButton(
                          key: const Key('feed-filters-reset'),
                          onPressed: () =>
                              _apply((area: area, filters: FeedFilters.none)),
                          child: Text(l.feedFiltersReset),
                        ),
                    ],
                  ),
                ),
              if (limitedArea && viewer != null && !checkingArea)
                InlineNotice(
                  message: l.affiliationFeedLocked,
                  action: Wrap(
                    children: [
                      TextButton(
                        onPressed: () async {
                          await context.push(AppRoutes.affiliationOf(kind));
                          if (context.mounted) {
                            ref.invalidate(myProfileProvider);
                          }
                        },
                        child: Text(l.affiliationHowToVerify),
                      ),
                      if (filters != null)
                        TextButton(
                          onPressed: () =>
                              _apply((area: Visibility.city, filters: filters)),
                          child: Text(l.discoveryCampus),
                        ),
                    ],
                  ),
                ),
              if (checkingArea || (limitedArea && viewer == null))
                if (profile.hasError)
                  InlineNotice(
                    message: apiFailureMessage(l, profile.error!),
                    tone: NoticeTone.error,
                    action: TextButton(
                      onPressed: () => ref.invalidate(myProfileProvider),
                      child: Text(l.errorRetry),
                    ),
                  )
                else
                  const Center(child: CircularProgressIndicator()),
              if (home && filters != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
                  child: Semantics(
                    header: true,
                    child: Text(
                      l.discoveryExplore,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: palette.ink,
                      ),
                    ),
                  ),
                ),
                DiscoveryTiles(
                  onThings: () => context.push(AppRoutes.thingsOf(area)),
                  onKind: (kind) =>
                      _apply((area: area, filters: filters.withKind(kind))),
                  thingsPreview: thingsPreview,
                ),
              ],
              if (home && kind == null) const SkillMatchesPreview(),
              const SizedBox(height: CampusSpace.sm),
              if (home && feed != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
                  child: Semantics(
                    header: true,
                    child: Text(
                      l.discoveryFeed,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                )
              else if (feed != null)
                SectionHeading(title: l.discoveryResults),
              ...?feed?.when(
                skipLoadingOnRefresh: kind == null,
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
                data: (page) {
                  final items = page.items.where(canShowListing).toList();
                  final (pinned: pinned, ordinary: ordinary) = query.isEmpty
                      ? splitPinned(items, clock.now())
                      : (pinned: <ListingOutput>[], ordinary: items);
                  final refreshing = feed.isRefreshing;
                  return [
                    if (!online)
                      SavedDataNotice(
                        area: filters == null
                            ? null
                            : searchCacheKey(
                                area,
                                filters,
                                query,
                                items: widget.items,
                              ),
                      ),
                    if (refreshing)
                      LinearProgressIndicator(
                        semanticsLabel: l.discoveryLoading,
                      ),
                    if (pinned.isNotEmpty) ...[
                      if (home)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: CampusSpace.xs,
                          ),
                          child: Semantics(
                            key: const Key('feed-pinned-header'),
                            header: true,
                            child: Text(
                              l.feedPinned,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      else
                        SectionHeading(
                          key: const Key('feed-pinned-header'),
                          title: l.feedPinned,
                        ),
                      for (final item in pinned)
                        _listingCard(context, item, compact: home),
                      if (!home && ordinary.isNotEmpty) const Divider(),
                    ],
                    for (final item in ordinary)
                      _listingCard(context, item, compact: home),
                    if (items.isEmpty)
                      StatePanel(
                        title: showingResults
                            ? l.feedSearchEmpty
                            : l.listingsEmpty,
                        description: showingResults
                            ? l.discoveryEmptyResults
                            : l.discoveryEmptyFeed,
                        icon: showingResults
                            ? Icons.search_off
                            : Icons.inbox_outlined,
                        action: filters != null && !filters.isEmpty
                            ? TextButton(
                                onPressed: () => _apply((
                                  area: area,
                                  filters: FeedFilters.none,
                                )),
                                child: Text(l.feedFiltersReset),
                              )
                            : null,
                      ),
                    if (page.nextPage != null)
                      DiscoveryPagination(
                        key: ValueKey((area, filters, query)),
                        loadMore: refreshing
                            ? null
                            : () => ref.read(provider.notifier).more(),
                      ),
                  ];
                },
              ),
            ],
          ),
        ),
      ),
    );
    return SearchShortcuts(
      onSearch: searchFocus.requestFocus,
      child: home
          ? DecoratedBox(
              decoration: BoxDecoration(gradient: palette.canvasGradient),
              child: scaffold,
            )
          : scaffold,
    );
  }

  void _chooseSearchScope(CampusSearchScope? scope) {
    if (scope == _searchScope) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() => _searchScope = scope);
  }

  Widget _searchScopeOptions(
    BuildContext context,
    CampusSearchScope? scope,
    ValueChanged<CampusSearchScope?> choose,
  ) {
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: CampusSpace.sm),
      child: Wrap(
        spacing: CampusSpace.sm,
        children: [
          for (final (option, label) in [
            (null, l.campusSearchListings),
            (CampusSearchScope.forum, l.forumTitle),
            (CampusSearchScope.skills, l.profileSkills),
            (CampusSearchScope.reference, l.campusReferenceTitle),
          ])
            ChoiceChip(
              label: Text(label),
              selected: option == scope,
              onSelected: (_) => choose(option),
            ),
        ],
      ),
    );
  }

  InputDecoration _searchDecoration(
    BuildContext context, {
    required bool home,
    required bool general,
  }) {
    final l = context.l10n;
    final base = InputDecoration(
      labelText: general ? l.campusSearchField : l.feedSearch,
      prefixIcon: Icon(Icons.search, size: home ? CampusSpace.lg : null),
      isDense: home,
      constraints: home
          ? const BoxConstraints(minHeight: CampusGeometry.target)
          : null,
      suffixIcon: ValueListenableBuilder(
        valueListenable: search,
        builder: (_, value, _) => value.text.isEmpty
            ? const SizedBox.shrink()
            : IconButton(
                key: const Key('feed-search-clear'),
                tooltip: l.feedSearchClear,
                icon: const Icon(Icons.clear),
                onPressed: () {
                  search.clear();
                  _submitSearch('');
                },
              ),
      ),
    );
    return home ? CampusFieldStyles.tinted(context, base) : base;
  }

  Widget _listingCard(
    BuildContext context,
    ListingOutput item, {
    required bool compact,
  }) => DiscoveryListingCard(
    compact: compact,
    key: ValueKey(item.id),
    item: item,
    onOpen: () => context.push('/listings/${item.id}'),
    saveAction: FavoriteButton(listing: item),
  );
}

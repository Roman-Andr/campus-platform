import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart' hide PhotoOutput;
import '../../core/api/api_failure_message.dart';
import '../../core/api/generated/panel_community_pages/models/community_page_output_cover.dart';
import '../../core/api/mutation_keys.dart';
import '../../core/auth/auth_session.dart';
import '../../core/l10n/l10n.dart';
import '../../core/photos/photo_image.dart';
import '../../core/photos/photo_upload.dart';
import '../../core/router/app_router.dart';
import '../assistant/presentation/assistant_context.dart';
import '../campus_reference/reference_screen.dart';
import '../complaints/presentation/complaint_form.dart';
import '../forum/forum_screens.dart';
import '../profile/application/my_profile.dart';
import 'club_catalog.dart';
import 'page_comment_api.dart';
import 'page_comment_thread.dart';
import 'page_polls.dart';
import 'publication_reaction_dialog.dart';

const communityPath = '/community-pages';
const clubCatalogPath = '/clubs';

final editableClubsProvider = FutureProvider.autoDispose(
  (ref) => _listCommunityPages(
    ref.watch(campusApiProvider).communityPages,
    editableClubs: true,
  ),
);

final _communitiesProvider = FutureProvider.autoDispose(
  (ref) => _listCommunityPages(ref.watch(campusApiProvider).communityPages),
);

Future<List<CommunityPageOutput>> _listCommunityPages(
  CommunityPagesClient api, {
  bool? editableClubs,
}) async {
  final pages = <CommunityPageOutput>[];
  const limit = 50;
  List<CommunityPageOutput> batch;
  do {
    batch = (await api.listCommunityPages(
      after: pages.lastOrNull?.id,
      limit: limit,
      editableClubs: editableClubs,
    )).items;
    pages.addAll(batch);
  } while (batch.length == limit);
  return pages;
}

final _pageProvider = FutureProvider.autoDispose.family((ref, String id) {
  return ref
      .watch(campusApiProvider)
      .communityPages
      .getCommunityPage(pageId: id);
});

final _subscriptionsProvider = FutureProvider.autoDispose.family((
  ref,
  String? cursor,
) {
  return ref
      .watch(campusApiProvider)
      .communityPages
      .listPageSubscriptions(cursor: cursor);
});

typedef _Posts = ({List<PagePostOutput> items, int? nextOffset});

final _postsProvider = AsyncNotifierProvider.autoDispose
    .family<_PagePosts, _Posts, String>(_PagePosts.new);

class _PagePosts extends AsyncNotifier<_Posts> {
  _PagePosts(this.id);
  final String id;
  late CancelToken _cancel;

  @override
  Future<_Posts> build() {
    final cancel = _cancel = CancelToken();
    ref.onDispose(cancel.cancel);
    return _fetch(ref.watch(campusApiProvider).communityPages, cancel, 0);
  }

  Future<_Posts> _fetch(
    CommunityPagesClient api,
    CancelToken cancel,
    int offset,
  ) async {
    const limit = 30;
    final batch = (await api.listPagePosts(
      pageId: id,
      offset: offset,
      limit: limit,
      cancelToken: cancel,
    )).items;
    return (
      items: batch,
      nextOffset: batch.length == limit ? offset + limit : null,
    );
  }

  Future<void> loadNext() async {
    final current = state.value;
    final offset = current?.nextOffset;
    if (current == null || offset == null || state.isLoading) return;
    final cancel = _cancel;
    try {
      final next = await _fetch(
        ref.read(campusApiProvider).communityPages,
        cancel,
        offset,
      );
      if (!ref.mounted || cancel.isCancelled) return;
      final seen = {for (final item in current.items) item.id};
      state = AsyncData((
        items: [
          ...current.items,
          ...next.items.where((item) => seen.add(item.id)),
        ],
        nextOffset: next.nextOffset,
      ));
    } catch (error, stack) {
      if (!cancel.isCancelled) state = AsyncError(error, stack);
    }
  }
}

final _clubListingsProvider = FutureProvider.autoDispose.family((
  ref,
  String id,
) async {
  final api = ref.watch(campusApiProvider).listings;
  final listings = <ListingOutput>[];
  String? cursor;
  do {
    final page = await api.listingFeed(clubPageId: id, cursor: cursor);
    listings.addAll(page.items);
    cursor = page.nextPage;
  } while (cursor != null);
  return listings;
});

final _editorsProvider = FutureProvider.autoDispose.family((
  ref,
  String id,
) async {
  return (await ref
          .watch(campusApiProvider)
          .communityPages
          .listClubEditors(pageId: id))
      .items;
});

class ClubListingLink extends ConsumerWidget {
  const ClubListingLink({required this.pageId, super.key});

  final String pageId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final club = ref.watch(_pageProvider(pageId)).value;
    if (club == null) return const SizedBox.shrink();
    return ActionChip(
      avatar: const Icon(Icons.groups_outlined),
      label: Text(club.name),
      onPressed: () => context.push('$communityPath/$pageId'),
    );
  }
}

class CommunitiesScreen extends ConsumerWidget {
  const CommunitiesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final pages = ref.watch(_communitiesProvider);
    final user = ref.watch(myProfileProvider).value;
    final student = user?.accountType == UserOutputAccountType.student;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.communitiesTitle),
        actions: [
          TextButton.icon(
            onPressed: () => context.push(clubCatalogPath),
            icon: const Icon(Icons.groups_outlined),
            label: Text(l.clubCatalogTitle),
          ),
          IconButton(
            icon: const Icon(Icons.menu_book_outlined),
            tooltip: l.campusReferenceTitle,
            onPressed: () => context.push(campusReferencePath),
          ),
          IconButton(
            icon: const Icon(Icons.forum_outlined),
            tooltip: l.forumTitle,
            onPressed: () => context.push(forumPath),
          ),
        ],
      ),
      floatingActionButton: student
          ? FloatingActionButton.extended(
              onPressed: () => _openCreateClub(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l.communityCreateClub),
            )
          : null,
      body: pages.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            _LoadError(error, () => ref.invalidate(_communitiesProvider)),
        data: (items) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(_communitiesProvider);
            await ref.read(_communitiesProvider.future);
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              if (items.isEmpty) ListTile(title: Text(l.communitiesEmpty)),
              for (final page in items)
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: Text(page.name),
                  subtitle: Text(
                    page.transferToId != null && page.transferToId == user?.id
                        ? l.communityTransferPending
                        : switch (page.kind) {
                            PageKind.club =>
                              page.frozen ? l.communityFrozen : l.communityClub,
                            PageKind.dormitory => l.communityDormitory,
                            PageKind.faculty => l.communityFaculty,
                            _ => l.communitiesTitle,
                          },
                  ),
                  onTap: () => context.push('$communityPath/${page.id}'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _openCreateClub(BuildContext context, WidgetRef ref) async {
  final created = await showDialog<CommunityPageOutput>(
    context: context,
    builder: (_) => const _CreateClubDialog(),
  );
  if (!context.mounted || created == null) return;
  ref.invalidate(_communitiesProvider);
  ref.invalidate(editableClubsProvider);
  ref.invalidate(clubCatalogProvider);
  await context.push('$communityPath/${created.id}');
}

class ClubCatalogScreen extends ConsumerStatefulWidget {
  const ClubCatalogScreen({super.key});

  @override
  ConsumerState<ClubCatalogScreen> createState() => _ClubCatalogScreenState();
}

class _ClubCatalogScreenState extends ConsumerState<ClubCatalogScreen> {
  String _search = '';
  ClubOrder _order = ClubOrder.activity;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final user = ref.watch(myProfileProvider).value;
    final query = (search: _search, order: _order);
    return Scaffold(
      appBar: AppBar(title: Text(l.clubCatalogTitle)),
      floatingActionButton: user?.accountType == UserOutputAccountType.student
          ? FloatingActionButton.extended(
              onPressed: () => _openCreateClub(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l.communityCreateClub),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    TextField(
                      decoration: InputDecoration(
                        labelText: l.clubCatalogSearch,
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (value) {
                        _debounce?.cancel();
                        _debounce = Timer(clubSearchDelay, () {
                          setState(() => _search = value.trim());
                        });
                      },
                    ),
                    DropdownButtonFormField<ClubOrder>(
                      initialValue: _order,
                      decoration: InputDecoration(labelText: l.clubCatalogSort),
                      items: [
                        DropdownMenuItem(
                          value: ClubOrder.activity,
                          child: Text(l.clubCatalogByActivity),
                        ),
                        DropdownMenuItem(
                          value: ClubOrder.name2,
                          child: Text(l.clubCatalogByName),
                        ),
                      ],
                      onChanged: (order) {
                        if (order != null) setState(() => _order = order);
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _ClubResults(key: ValueKey(query), query: query),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClubResults extends ConsumerStatefulWidget {
  const _ClubResults({required this.query, super.key});

  final ClubCatalogQuery query;

  @override
  ConsumerState<_ClubResults> createState() => _ClubResultsState();
}

class _ClubResultsState extends ConsumerState<_ClubResults> {
  bool _loadingMore = false;
  Object? _error;

  Future<void> _loadMore() async {
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      await ref.read(clubCatalogProvider(widget.query).notifier).loadNext();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = clubCatalogProvider(widget.query);
    return ref
        .watch(provider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) =>
              _LoadError(error, () => ref.invalidate(provider)),
          data: (page) => RefreshIndicator(
            onRefresh: () async {
              setState(() => _error = null);
              ref.invalidate(provider);
              await ref.read(provider.future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
              children: [
                if (page.items.isEmpty)
                  ListTile(title: Text(l.clubCatalogEmpty)),
                for (final club in page.items) _ClubCard(club: club),
                if (_error case final error?) _LoadError(error, _loadMore),
                if (page.nextPage != null && _error == null)
                  Center(
                    child: OutlinedButton(
                      onPressed: _loadingMore ? null : _loadMore,
                      child: Text(l.clubCatalogLoadMore),
                    ),
                  ),
              ],
            ),
          ),
        );
  }
}

class _ClubCard extends StatelessWidget {
  const _ClubCard({required this.club});

  final ClubCard club;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Card(
      child: ListTile(
        leading: SizedBox(
          width: 56,
          height: 56,
          child: switch (club.cover) {
            PhotoOutput(:final id, :final previewUrl) => CampusPhoto(
              url: previewUrl,
              cacheKey: '$id/preview',
            ),
            _ => const PhotoPlaceholder(icon: Icons.groups_outlined),
          },
        ),
        title: Text(club.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (club.description.isNotEmpty)
              Text(
                club.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            Text(l.clubCatalogPostCount(club.publicationCount)),
            if (club.frozen) Text(l.communityFrozen),
            if (club.inactive) Text(l.clubCatalogInactive),
          ],
        ),
        onTap: () => context.push('$communityPath/${club.id}'),
      ),
    );
  }
}

final _personalPageProvider = FutureProvider.autoDispose.family((
  ref,
  String ownerId,
) async {
  final page = await ref
      .watch(campusApiProvider)
      .communityPages
      .openPersonalPage(
        ownerId: ownerId,
        options: Options(
          headers: {'Idempotency-Key': MutationKeys().of(ownerId)},
        ),
      );
  return page.id;
});

class PersonalPageEntry extends ConsumerWidget {
  const PersonalPageEntry({required this.ownerId, super.key});
  final String ownerId;

  static Future<void> open(BuildContext context, String ownerId) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => PersonalPageEntry(ownerId: ownerId)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _personalPageProvider(ownerId);
    return ref
        .watch(provider)
        .when(
          data: (id) => CommunityScreen(id: id),
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(
            appBar: AppBar(title: Text(context.l10n.personalPageTitle)),
            body: _LoadError(error, () => ref.invalidate(provider)),
          ),
        );
  }
}

class CommunityScreen extends ConsumerWidget {
  const CommunityScreen({required this.id, super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final result = ref.watch(_pageProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(result.value?.name ?? l.communitiesTitle)),
      body: result.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            _LoadError(error, () => ref.invalidate(_pageProvider(id))),
        data: (page) => _CommunityBody(page: page),
      ),
    );
  }
}

class MyPageSubscriptionsScreen extends ConsumerStatefulWidget {
  const MyPageSubscriptionsScreen({super.key});

  @override
  ConsumerState<MyPageSubscriptionsScreen> createState() =>
      _MyPageSubscriptionsScreenState();
}

class _MyPageSubscriptionsScreenState
    extends ConsumerState<MyPageSubscriptionsScreen> {
  final _cursors = <String?>[null];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final request = _subscriptionsProvider(_cursors.last);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.pageSubscriptionsTitle),
        actions: [
          IconButton(
            tooltip: l.subscriptionFeedTitle,
            onPressed: () => context.push(AppRoutes.subscriptionFeed),
            icon: const Icon(Icons.dynamic_feed_outlined),
          ),
        ],
      ),
      body: ref
          .watch(request)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) =>
                _LoadError(error, () => ref.invalidate(request)),
            data: (page) => RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(request);
                await ref.read(request.future);
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (page.items.isEmpty)
                    ListTile(title: Text(l.pageSubscriptionsEmpty)),
                  for (final item in page.items)
                    ListTile(
                      title: Text(item.name),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await context.push(
                          '$communityPath/${Uri.encodeComponent(item.id)}',
                        );
                        if (mounted) ref.invalidate(request);
                      },
                    ),
                  if (_cursors.length > 1 || page.nextPage != null)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        if (_cursors.length > 1)
                          TextButton(
                            onPressed: () => setState(_cursors.removeLast),
                            child: Text(l.pageSubscriptionsPrevious),
                          ),
                        if (page.nextPage case final next?)
                          TextButton(
                            onPressed: () => setState(() => _cursors.add(next)),
                            child: Text(l.pageSubscriptionsNext),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
    );
  }
}

class _CommunityBody extends ConsumerStatefulWidget {
  const _CommunityBody({required this.page});
  final CommunityPageOutput page;

  @override
  ConsumerState<_CommunityBody> createState() => _CommunityBodyState();
}

class _CommunityBodyState extends ConsumerState<_CommunityBody> {
  final _keys = MutationKeys();
  bool _saving = false;
  Object? _error;

  bool _loadingPosts = false;

  Future<void> _loadPosts() async {
    setState(() => _loadingPosts = true);
    try {
      await ref.read(_postsProvider(widget.page.id).notifier).loadNext();
    } finally {
      if (mounted) setState(() => _loadingPosts = false);
    }
  }

  void _refresh() {
    ref.invalidate(_pageProvider(widget.page.id));
    ref.invalidate(_postsProvider(widget.page.id));
    ref.invalidate(_editorsProvider(widget.page.id));
    ref.invalidate(_clubListingsProvider(widget.page.id));
    ref.invalidate(_communitiesProvider);
    ref.invalidate(editableClubsProvider);
    ref.invalidate(clubCatalogProvider);
  }

  Future<void> _change(
    String intent,
    Future<void> Function(Options) send, {
    VoidCallback? onSaved,
  }) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await send(Options(headers: {'Idempotency-Key': _keys.of(intent)}));
      _keys.done(intent);
      if (mounted) (onSaved ?? _refresh)();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _post([PagePostOutput? initial]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PostDialog(page: widget.page, initial: initial),
    );
    if (mounted && saved == true) _refresh();
  }

  Future<void> _poll([PagePostOutput? initial]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => PollEditorDialog(page: widget.page, initial: initial),
    );
    if (mounted && saved == true) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final page = widget.page;
    final id = page.id;
    final user = ref.watch(myProfileProvider).value;
    final owner = user != null && page.ownerId == user.id;
    final offered = user != null && page.transferToId == user.id;
    final api = ref.watch(campusApiProvider);
    final posts = ref.watch(_postsProvider(id));
    final listings = page.kind == PageKind.club
        ? ref.watch(_clubListingsProvider(id))
        : null;
    final editors = owner && page.kind == PageKind.club
        ? ref.watch(_editorsProvider(id))
        : null;

    Future<void> member(bool transfer) async {
      final target = await _prompt(
        context,
        transfer ? l.communityOfferTransfer : l.communityAddEditor,
        l.communityUserId,
      );
      if (target == null || !mounted) return;
      final data = MemberInput(userId: target);
      await _change(
        '${transfer ? 'transfer' : 'editor'}:$target',
        (options) => transfer
            ? api.communityPages.offerClubTransfer(
                pageId: id,
                body: data,
                options: options,
              )
            : api.communityPages.addClubEditor(
                pageId: id,
                body: data,
                options: options,
              ),
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        _refresh();
        await ref.read(_postsProvider(id).future);
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (page.cover case final PhotoOutput cover)
            AspectRatio(
              aspectRatio: 2.5,
              child: CampusPhoto(url: cover.url, cacheKey: 'cover:${cover.id}'),
            ),
          if (page.description.isNotEmpty) Text(page.description),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l.pageSubscriberCount(page.subscriberCount)),
              if (page.kind == PageKind.club)
                AssistantContextButton(
                  target: (kind: AssistantContextKind.club, id: id),
                ),
              if (page.canSubscribe || page.subscribed)
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () => _change(
                          page.subscribed ? 'unsubscribe' : 'subscribe',
                          (options) => page.subscribed
                              ? api.communityPages.unsubscribeFromPage(
                                  pageId: id,
                                  options: options,
                                )
                              : api.communityPages.subscribeToPage(
                                  pageId: id,
                                  options: options,
                                ),
                          onSaved: () {
                            ref.invalidate(_pageProvider(id));
                            ref.invalidate(_subscriptionsProvider);
                            ref.invalidate(_postsProvider(id));
                          },
                        ),
                  child: Text(
                    page.subscribed ? l.pageSubscribed : l.pageSubscribe,
                  ),
                ),
            ],
          ),
          if (page.kind == PageKind.personal && page.canPublish)
            DropdownButtonFormField<String>(
              key: ValueKey(page.commentPolicy),
              initialValue: page.commentPolicy,
              decoration: InputDecoration(labelText: l.pageCommentPolicy),
              items: [
                DropdownMenuItem(
                  value: 'everyone',
                  child: Text(l.pageEveryone),
                ),
                DropdownMenuItem(
                  value: 'subscribers',
                  child: Text(l.pageSubscribers),
                ),
                DropdownMenuItem(value: 'nobody', child: Text(l.pageNobody)),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value == null) return;
                      unawaited(
                        _change(
                          'policy:$value',
                          (options) => api.communityPages.setPageComments(
                            pageId: id,
                            body: CommentSettings(
                              policy: CommentSettingsPolicy.fromJson(value),
                            ),
                            options: options,
                          ),
                        ),
                      );
                    },
            ),
          if (page.frozen) Text(l.communityFrozen),
          if (page.inactive) Text(l.clubCatalogInactive),
          if (_error case final error?) Text(apiFailureMessage(l, error)),
          if (offered || (owner && page.transferToId != null))
            ListTile(
              title: Text(l.communityTransferPending),
              subtitle: owner ? Text(page.transferToId!) : null,
              trailing: TextButton(
                onPressed: _saving
                    ? null
                    : () => _change(
                        'cancel',
                        (options) => api.communityPages.cancelClubTransfer(
                          pageId: id,
                          options: options,
                        ),
                      ),
                child: Text(l.communityCancel),
              ),
              leading: offered
                  ? IconButton(
                      tooltip: l.communityAccept,
                      icon: const Icon(Icons.check),
                      onPressed: _saving
                          ? null
                          : () => _change(
                              'accept',
                              (options) =>
                                  api.communityPages.acceptClubTransfer(
                                    pageId: id,
                                    options: options,
                                  ),
                            ),
                    )
                  : null,
            ),
          Wrap(
            spacing: 8,
            children: [
              if (page.canPublish)
                FilledButton(
                  onPressed: _saving ? null : _post,
                  child: Text(l.communityNewPost),
                ),
              if (page.canPublish &&
                  page.pollMinOptions != null &&
                  page.pollMaxOptions != null)
                OutlinedButton(
                  onPressed: _saving ? null : _poll,
                  child: Text(l.communityNewPoll),
                ),
              if (page.canPublish && page.kind == PageKind.club)
                TextButton(
                  onPressed: () => context.push(
                    Uri(
                      path: '/event/new',
                      queryParameters: {'club': id},
                    ).toString(),
                  ),
                  child: Text(l.communityClubEvent),
                ),
              if (owner && page.kind == PageKind.club) ...[
                TextButton(
                  onPressed: _saving ? null : () => member(false),
                  child: Text(l.communityAddEditor),
                ),
                TextButton(
                  onPressed: _saving ? null : () => member(true),
                  child: Text(l.communityOfferTransfer),
                ),
                TextButton(
                  onPressed: _saving
                      ? null
                      : () async {
                          if (!await _confirm(context, l.communityDeleteClub) ||
                              !context.mounted) {
                            return;
                          }
                          await _change(
                            'delete-club',
                            (options) => api.communityPages.deleteClub(
                              pageId: id,
                              options: options,
                            ),
                          );
                          if (context.mounted && _error == null) {
                            context.go(communityPath);
                          }
                        },
                  child: Text(l.communityDeleteClub),
                ),
              ],
            ],
          ),
          if (editors != null)
            ...editors.when(
              error: (error, _) => [Text(apiFailureMessage(l, error))],
              loading: () => [const LinearProgressIndicator()],
              data: (items) => [
                for (final editor in items)
                  ListTile(
                    title: Text(editor.name),
                    trailing: IconButton(
                      tooltip: l.communityRemoveEditor,
                      icon: const Icon(Icons.person_remove_outlined),
                      onPressed: _saving
                          ? null
                          : () => _change(
                              'remove:${editor.id}',
                              (options) => api.communityPages.deleteClubEditor(
                                pageId: id,
                                userId: editor.id,
                                options: options,
                              ),
                            ),
                    ),
                  ),
              ],
            ),
          Text(l.communityPosts, style: Theme.of(context).textTheme.titleLarge),
          ...posts.when(
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [
              _LoadError(error, () => ref.invalidate(_postsProvider(id))),
            ],
            data: (batch) => [
              if (batch.items.isEmpty)
                ListTile(title: Text(l.communityNoPosts)),
              for (final post in batch.items) _publicationCard(page, post, api),
              if (batch.nextOffset != null)
                TextButton(
                  onPressed: _loadingPosts ? null : _loadPosts,
                  child: Text(l.pageMorePosts),
                ),
            ],
          ),
          if (listings != null) ...[
            Text(
              l.communityListings,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ...listings.when(
              loading: () => [const LinearProgressIndicator()],
              error: (error, _) => [
                _LoadError(
                  error,
                  () => ref.invalidate(_clubListingsProvider(id)),
                ),
              ],
              data: (items) => [
                if (items.isEmpty) ListTile(title: Text(l.communityNoListings)),
                for (final item in items)
                  ListTile(
                    title: Text(item.title),
                    subtitle: Text(item.authorName),
                    onTap: () => context.push('/listings/${item.id}'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openPageComments(
    CommunityPageOutput page,
    PagePostOutput post,
  ) async {
    final origin = ModalRoute.of(context);
    final storage = ref.read(authStorageProvider);
    final owner = storage.current?.sessionIdentity;
    if (owner == null || origin?.isCurrent != true) return;
    final pageProvider = _pageProvider(page.id);
    final postsProvider = _postsProvider(page.id);

    bool sourceIsCurrent() {
      if (!mounted ||
          origin?.isActive != true ||
          widget.page.id != page.id ||
          !identical(storage.current?.sessionIdentity, owner) ||
          ref.read(authStatusProvider).value !=
              AuthenticationStatus.authenticated) {
        return false;
      }
      final latest = ref.read(pageProvider).asData?.value;
      final posts = ref.read(postsProvider).asData?.value.items;
      return latest?.id == page.id &&
          latest?.commentPolicy == page.commentPolicy &&
          posts?.any(
                (item) =>
                    item.id == post.id &&
                    item.pageId == page.id &&
                    item.status == PostStatus.published &&
                    item.closed == post.closed,
              ) ==
              true;
    }

    if (!sourceIsCurrent()) return;
    final scope = PageCommentScope(
      pageId: page.id,
      postId: post.id,
      owner: owner,
    );
    final api = PageCommentApi(ref.read(campusApiProvider).communityPages);
    final changes = StreamController<void>.broadcast();
    void changed() {
      if (!changes.isClosed) changes.add(null);
    }

    final identity = storage.sessionIdentityChanges.listen((_) => changed());
    final auth = ref.listenManual(authStatusProvider, (_, _) => changed());
    final pageWatch = ref.listenManual(pageProvider, (_, _) => changed());
    final postsWatch = ref.listenManual(postsProvider, (_, _) => changed());
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PageCommentThread(
          scope: scope,
          read: api.read,
          write: api.write,
          sourceIsCurrent: sourceIsCurrent,
          sourceChanges: changes.stream,
          labels: _pageCommentLabels(context.l10n),
          management: PageCommentManagement(
            labels: _pageCommentManagementLabels(context),
            edit: api.edit,
            delete: api.delete,
            hide: api.hide,
          ),
        ),
      );
    } finally {
      auth.close();
      pageWatch.close();
      postsWatch.close();
      await identity.cancel();
      await changes.close();
    }
  }

  Widget _publicationCard(
    CommunityPageOutput page,
    PagePostOutput post,
    CampusApi api,
  ) {
    final l = context.l10n;
    Future<void> deletePost() async {
      if (!await _confirm(context, l.communityDeletePost) || !mounted) return;
      await _change(
        'delete:${post.id}',
        (options) => api.communityPages.deletePagePost(
          pageId: page.id,
          postId: post.id,
          options: options,
        ),
      );
    }

    Future<void> hidePost() async {
      final reason = await _prompt(
        context,
        l.communityHide,
        l.communityHideReason,
      );
      if (reason == null || !mounted) return;
      await _change('hide:${post.id}:$reason', (options) async {
        await api.moderationSanctions.temporarilyHideContent(
          targetType: ComplaintTargetType.publication,
          targetId: post.id,
          body: HideInput(reason: reason),
          options: options,
        );
      });
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(post.pageName, style: Theme.of(context).textTheme.titleMedium),
            if (post.status == PostStatus.hidden) Text(l.communityHidden),
            if (post.editedAt != null) Text(l.communityEdited),
            if (post.pinnedUntil != null) Text(l.communityPinned),
            if (post.closed) Text(l.communityClosed),
            if (post.body.isNotEmpty) Text(post.body),
            if (post.poll case final PollResult poll)
              PagePollBallot(
                key: ValueKey(post.id),
                post: post,
                poll: poll,
                onVote: () => ref.invalidate(_postsProvider(page.id)),
              ),
            for (final photo in post.photos)
              AspectRatio(
                aspectRatio: 1.6,
                child: CampusPhoto(
                  url: photo.url,
                  cacheKey: 'post:${photo.id}',
                ),
              ),
            Wrap(
              children: [
                if (post.status == PostStatus.published)
                  TextButton.icon(
                    key: ValueKey('page-comments:${post.id}'),
                    onPressed: () => _openPageComments(page, post),
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(l.pageThreadTitle),
                  ),
                if (post.status == PostStatus.published)
                  TextButton.icon(
                    key: ValueKey('page-reactions:${post.id}'),
                    onPressed: () => openPublicationReactions<_Posts>(
                      context: context,
                      ref: ref,
                      publicationId: post.id,
                      pageId: page.id,
                      source: _postsProvider(page.id),
                      stillPresent: (result) => result.items.any(
                        (item) =>
                            item.id == post.id &&
                            item.pageId == page.id &&
                            item.status == PostStatus.published,
                      ),
                    ),
                    icon: const Icon(Icons.favorite_border),
                    label: Text(l.publicationReactionsTitle),
                  ),
                if (post.status == PostStatus.published)
                  ReportContentButton(
                    type: ComplaintTargetType.publication,
                    id: post.id,
                    subject: post.pageName,
                  ),
                if (post.canEdit) ...[
                  if (page.kind == PageKind.personal &&
                      post.status == PostStatus.published)
                    IconButton(
                      tooltip: post.closed
                          ? l.pageOpenComments
                          : l.pageCloseComments,
                      icon: Icon(
                        post.closed
                            ? Icons.chat_bubble_outline
                            : Icons.comments_disabled_outlined,
                      ),
                      onPressed: _saving
                          ? null
                          : () => _change(
                              'comments:${post.id}:${!post.closed}',
                              (options) => api.communityPages.setPostComments(
                                pageId: page.id,
                                postId: post.id,
                                closed: !post.closed,
                                options: options,
                              ),
                            ),
                    ),
                  if (post.status == PostStatus.published &&
                      switch (post.poll) {
                        final PollResult poll =>
                          poll.totalVotes == 0 &&
                              page.pollMinOptions != null &&
                              page.pollMaxOptions != null,
                        _ => true,
                      })
                    IconButton(
                      tooltip: l.communityEdit,
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: _saving
                          ? null
                          : () => post.poll is PollResult
                                ? _poll(post)
                                : _post(post),
                    ),
                  IconButton(
                    tooltip: l.communityDelete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _saving ? null : deletePost,
                  ),
                ],
                if (page.canTemporarilyHide &&
                    post.status == PostStatus.published)
                  IconButton(
                    tooltip: l.communityHide,
                    icon: const Icon(Icons.visibility_off_outlined),
                    onPressed: _saving ? null : hidePost,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError(this.error, this.retry);
  final Object error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(switch (ApiFailure.from(error)) {
      ProblemFailure(status: 404) => context.l10n.pageUnavailable,
      _ => apiFailureMessage(context.l10n, error),
    }),
    trailing: IconButton(
      tooltip: context.l10n.communityRetry,
      icon: const Icon(Icons.refresh),
      onPressed: retry,
    ),
  );
}

Future<bool> _confirm(BuildContext context, String title) async {
  final l = context.l10n;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.communityCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.communityDelete),
            ),
          ],
        ),
      ) ??
      false;
}

Future<String?> _prompt(BuildContext context, String title, String label) {
  return showDialog<String>(
    context: context,
    builder: (context) {
      var value = '';
      return AlertDialog(
        title: Text(title),
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onChanged: (text) => value = text.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.communityCancel),
          ),
          FilledButton(
            onPressed: () {
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: Text(context.l10n.communitySave),
          ),
        ],
      );
    },
  );
}

mixin _CommunityDialogAction<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  bool _busy = false;
  String? _error;

  final _keys = MutationKeys();

  Options _mutationOptions(Object body) =>
      Options(headers: {'Idempotency-Key': _keys.of(jsonEncode(body))});

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = apiFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _CreateClubDialog extends ConsumerStatefulWidget {
  const _CreateClubDialog();

  @override
  ConsumerState<_CreateClubDialog> createState() => _CreateClubDialogState();
}

class _CreateClubDialogState extends ConsumerState<_CreateClubDialog>
    with _CommunityDialogAction<_CreateClubDialog> {
  String _name = '';
  String _description = '';
  String? _cover;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final suggestions = _name.isEmpty
        ? const <SimilarClub>[]
        : ref.watch(clubSuggestionsProvider(_name)).asData?.value ?? [];
    return AlertDialog(
      title: Text(l.communityCreateClub),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(labelText: l.communityName),
              enabled: !_busy,
              onChanged: (value) => setState(() => _name = value.trim()),
            ),
            if (suggestions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.clubCatalogSimilar,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final club in suggestions) Text(club.name),
                  ],
                ),
              ),
            TextField(
              decoration: InputDecoration(labelText: l.communityDescription),
              maxLines: 3,
              enabled: !_busy,
              onChanged: (value) => _description = value.trim(),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final ids = await _pickPhotos(ref, 1);
                      if (mounted && ids.isNotEmpty) {
                        setState(() => _cover = ids.single);
                      }
                    }),
              child: Text(
                _cover == null ? l.communityCover : l.communityReplaceCover,
              ),
            ),
            if (_error case final error?) Text(error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(l.communityCancel),
        ),
        FilledButton(
          onPressed: _busy || _name.isEmpty
              ? null
              : () => _run(() async {
                  final data = CommunityPageInput(
                    name: _name,
                    description: _description,
                    coverId: _cover,
                  );
                  final created = await ref
                      .read(campusApiProvider)
                      .communityPages
                      .createClub(body: data, options: _mutationOptions(data));
                  if (context.mounted) Navigator.pop(context, created);
                }),
          child: Text(l.communitySave),
        ),
      ],
    );
  }
}

class _PostDialog extends ConsumerStatefulWidget {
  const _PostDialog({required this.page, this.initial});
  final CommunityPageOutput page;
  final PagePostOutput? initial;

  @override
  ConsumerState<_PostDialog> createState() => _PostDialogState();
}

class _PostDialogState extends ConsumerState<_PostDialog>
    with _CommunityDialogAction<_PostDialog> {
  late final _body = TextEditingController(text: widget.initial?.body);
  late final _ids =
      widget.initial?.photos.map((photo) => photo.id).toList() ?? <String>[];
  late bool _closed = widget.initial?.closed ?? false;
  late DateTime? _pin = widget.initial?.pinnedUntil;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _choosePin() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _pin?.toLocal() ?? now,
      firstDate: now,
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_pin?.toLocal() ?? now),
    );
    if (time == null || !mounted) return;
    setState(
      () => _pin = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final limit = ref.watch(photoConfigProvider).listingLimit;
    final initial = widget.initial;
    return AlertDialog(
      title: Text(initial == null ? l.communityNewPost : l.communityEdit),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _body,
              autofocus: true,
              maxLines: 5,
              enabled: !_busy,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: l.communityPostBody),
            ),
            for (final (index, id) in _ids.indexed)
              ListTile(
                title: Text(l.photoCount(index + 1, _ids.length)),
                trailing: IconButton(
                  tooltip: l.photoRemove,
                  icon: const Icon(Icons.close),
                  onPressed: _busy
                      ? null
                      : () => setState(() => _ids.remove(id)),
                ),
              ),
            TextButton(
              onPressed: _busy || _ids.length >= limit
                  ? null
                  : () => _run(() async {
                      final ids = await _pickPhotos(ref, limit - _ids.length);
                      if (mounted) setState(() => _ids.addAll(ids));
                    }),
              child: Text(l.photoChoose),
            ),
            SwitchListTile(
              title: Text(l.communityClosed),
              value: _closed,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _closed = value),
            ),
            ListTile(
              title: Text(l.communityPinUntil),
              subtitle: _pin == null
                  ? null
                  : Text(
                      '${MaterialLocalizations.of(context).formatCompactDate(_pin!.toLocal())} '
                      '${TimeOfDay.fromDateTime(_pin!.toLocal()).format(context)}',
                    ),
              onTap: _busy ? null : _choosePin,
              trailing: _pin == null
                  ? null
                  : IconButton(
                      tooltip: l.communityUnpin,
                      icon: const Icon(Icons.close),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _pin = null),
                    ),
            ),
            if (_error case final error?) Text(error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(l.communityCancel),
        ),
        FilledButton(
          onPressed: _busy || (_body.text.trim().isEmpty && _ids.isEmpty)
              ? null
              : () => _run(() async {
                  final body = PagePostInput(
                    body: _body.text.trim(),
                    photoIds: _ids,
                    pinnedUntil: _pin,
                    closed: _closed,
                  );
                  final options = _mutationOptions(body);
                  final api = ref.read(campusApiProvider).communityPages;
                  if (initial == null) {
                    await api.publishPagePost(
                      pageId: widget.page.id,
                      body: body,
                      options: options,
                    );
                  } else {
                    await api.editPagePost(
                      pageId: widget.page.id,
                      postId: initial.id,
                      body: body,
                      options: options,
                    );
                  }
                  if (context.mounted) Navigator.pop(context, true);
                }),
          child: Text(l.communitySave),
        ),
      ],
    );
  }
}

Future<List<String>> _pickPhotos(WidgetRef ref, int limit) async {
  final picker = ref.read(photoPickerProvider);
  final uploader = ref.read(photoUploaderProvider);
  final files = await picker.gallery(limit: limit);
  final ids = <String>[];
  for (final file in files) {
    final uploaded = await uploader.upload(
      await file.readAsBytes(),
      filename: file.name,
    );
    if (photoFileStatus(uploaded) != PhotoFileStatus.ready) {
      throw const FormatException('Photo rejected');
    }
    ids.add(uploaded.id);
  }
  return ids;
}

PageCommentLabels _pageCommentLabels(AppLocalizations l) => (
  title: l.pageThreadTitle,
  close: l.pageThreadClose,
  empty: l.pageThreadEmpty,
  more: l.pageThreadMore,
  refresh: l.pageThreadRefresh,
  retry: l.errorRetry,
  send: l.chatSend,
  draft: l.pageThreadDraft,
  reply: l.forumReply,
  clearReply: l.pageThreadClearReply,
  deleted: l.pageThreadDeleted,
  hidden: l.forumHidden,
  quoteUnavailable: l.forumQuoteUnavailable,
  readOnly: l.pageThreadReadOnly,
  loadFailed: l.pageThreadLoadFailed,
  notAvailable: l.pageThreadUnavailable,
  writeFailed: l.pageThreadWriteFailed,
  uncertain: l.pageThreadUncertain,
  posted: l.pageThreadPosted,
);

PageCommentManagementLabels _pageCommentManagementLabels(BuildContext context) {
  final l = context.l10n;
  return (
    edit: l.pageManageCommentEdit,
    delete: l.pageManageCommentDelete,
    hide: l.pageManageCommentHide,
    cancel: MaterialLocalizations.of(context).cancelButtonLabel,
    save: l.profileSave,
    confirmDelete: l.pageManageCommentConfirmDelete,
    confirmHide: l.pageManageCommentConfirmHide,
    failed: l.pageManageCommentFailed,
    uncertain: l.pageManageCommentUncertain,
  );
}

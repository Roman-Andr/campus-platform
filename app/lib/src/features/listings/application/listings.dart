import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart' show CancelToken, Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/database/offline_snapshot.dart';
import '../../affiliations/domain/affiliation.dart';
import '../../chat/application/chats.dart';
import '../../profile/application/my_profile.dart';
import '../data/listings_repository.dart';
import '../domain/feed.dart';
import '../domain/saved_search.dart';
import 'feed_filters.dart';
import 'interaction_timeline.dart';
import 'meeting.dart';
import 'my_listings.dart';
import 'purchase.dart';
import 'waitlist.dart';

part 'listings.g.dart';

// The HTTP transport already retries transient failures. Expected API errors
// must reach the UI immediately, with an explicit retry action.
Duration? listingRetry(int retryCount, Object error) => null;

bool listingAccessLost(Object? error) =>
    error != null &&
    switch (ApiFailure.from(error)) {
      ProblemFailure(status: 401 || 403 || 404) => true,
      _ => false,
    };

final feedSearchProvider = NotifierProvider<FeedSearch, String>(FeedSearch.new);
final _itemsSearchProvider = NotifierProvider<FeedSearch, String>(
  FeedSearch.new,
);

NotifierProvider<FeedSearch, String> discoverySearchProvider({
  required bool items,
}) => items ? _itemsSearchProvider : feedSearchProvider;

class FeedSearch extends Notifier<String> {
  @override
  String build() => '';
  void search(String value) => state = value.trim();
}

String? _feedText(String value) => value.isEmpty ? null : value;

@Riverpod(retry: listingRetry)
class ListingFeed extends _$ListingFeed {
  bool _loading = false;
  Object? _generation;

  @override
  Future<PageListingOutput> build(
    Visibility area, {
    bool items = false,
    FeedQuery? selection,
  }) async {
    _generation = null;
    _loading = false;
    ref.watch(authStatusProvider.select((s) => s.value));
    final search = selection != null
        ? selection.query
        : _feedText(ref.watch(discoverySearchProvider(items: items)));
    final online = ref.watch(networkStatusProvider);
    final kind = affiliationKind(area);
    if (kind != null) {
      final membership = ref.watch(
        myProfileProvider.select((profile) {
          final user = profile.value;
          return (user?.id, user?.confirmedAreaId(kind));
        }),
      );
      if (membership.$2 == null) {
        return const PageListingOutput(items: [], nextPage: null);
      }
    }
    final filters = selection != null
        ? selection.filters
        : await ref.watch(feedFilterSelectionProvider(items: items).future);
    // Scoped results require a fresh server authorization. In particular,
    // a former member must not be shown another area's cached results.
    if (kind != null || search == '') return _fetch(filters, search);
    final operation = ref;
    final storage = operation.read(authStorageProvider);
    final session = storage.current?.sessionIdentity;
    final owner = await storage.cacheNamespace();
    if (!storage.isWeb &&
        (!operation.mounted || storage.current?.sessionIdentity != session)) {
      throw const CancelledFailure();
    }
    final cache = ref.read(listingsCacheProvider);
    final key = searchCacheKey(area, filters, search ?? '', items: items);
    final stored = await cache.load(owner, key);
    final cached = stored == null ? null : _cacheableFeed(stored);
    if (!online && cached != null) return cached;
    try {
      final page = await _fetch(filters, search);
      // A web feed can finish after a route change. Its cache already belongs
      // to the server session that fetched it and is needed on reload.
      if (storage.isWeb ||
          (operation.mounted && storage.current?.sessionIdentity == session)) {
        await cache.save(owner, key, _cacheableFeed(page));
      }
      return page;
    } catch (error) {
      if (ApiFailure.from(error) is NetworkFailure && cached != null) {
        return cached;
      }
      rethrow;
    }
  }

  Future<PageListingOutput> _fetch(
    FeedFilters filters,
    String? search, {
    String? cursor,
  }) => ref
      .read(campusApiProvider)
      .listings
      .listingFeed(
        area: area,
        q: search,
        kind: filters.kind?.apiValue,
        catalog: items ? ListingCatalog.items : null,
        categoryId: filters.categoryId,
        dormitoryId: filters.dormitoryId,
        cursor: cursor,
      );

  Future<void> more() async {
    final previous = state.value;
    if (_loading ||
        !ref.read(networkStatusProvider) ||
        state.isLoading ||
        previous == null ||
        previous.nextPage == null) {
      return;
    }
    final operation = ref;
    final storage = operation.read(authStorageProvider);
    final session = storage.current?.sessionIdentity;
    _loading = true;
    final search = selection != null
        ? selection!.query
        : _feedText(ref.read(discoverySearchProvider(items: items)));
    final generation = Object();
    _generation = generation;
    try {
      final filters =
          selection?.filters ??
          ref.read(feedFilterSelectionProvider(items: items)).value ??
          FeedFilters.none;
      final page = await _fetch(filters, search, cursor: previous.nextPage);
      if (!ref.mounted || _generation != generation) return;
      final combined = PageListingOutput(
        items: {
          for (final item in [...previous.items, ...page.items]) item.id: item,
        }.values.toList(),
        nextPage: page.nextPage,
      );
      if (affiliationKind(area) == null && search != '') {
        final owner = await storage.cacheNamespace();
        if (!operation.mounted || storage.current?.sessionIdentity != session) {
          return;
        }
        await operation
            .read(listingsCacheProvider)
            .save(
              owner,
              searchCacheKey(area, filters, search ?? '', items: items),
              _cacheableFeed(combined),
            );
      }
      if (ref.mounted && _generation == generation) state = AsyncData(combined);
    } finally {
      if (_generation == generation) _loading = false;
    }
  }
}

@Riverpod(retry: listingRetry)
Future<List<CategoryOutput>> listingCategories(Ref ref) async =>
    (await ref.watch(campusApiProvider).listings.categories()).items;

final nonFoodListingCategoriesProvider =
    Provider.autoDispose<AsyncValue<List<CategoryOutput>>>(
      (ref) => ref
          .watch(listingCategoriesProvider)
          .whenData(
            (items) => [
              for (final item in items)
                if (item.foodLifetimeMinutes == null) item,
            ],
          ),
    );

@Riverpod(retry: listingRetry)
Future<ListingOutput> listing(Ref ref, String id) {
  final api = ref.watch(campusApiProvider).listings;
  return offlineSnapshot(
    ref,
    'listing/$id',
    fetch: () => api.getListing(listingId: id),
    decode: ListingOutput.fromJson,
    encode: (item) {
      final own = ref.read(myProfileProvider).value?.id == item.authorId;
      final scopeAllowed = own || affiliationKind(item.visibility) == null;
      return scopeAllowed &&
              item.status != ListingStatus.hidden &&
              item.lostAndFoundDetails?.category !=
                  LostAndFoundCategory.document
          ? item.toJson()
          : null;
    },
  );
}

@Riverpod(retry: listingRetry)
Future<PageInteractionOutput> incoming(Ref ref, String id, String? cursor) =>
    ref
        .watch(campusApiProvider)
        .listings
        .listingInteractions(listingId: id, cursor: cursor);

/// Processed photos of a listing in their order. Their links are signed
/// and short-lived, so the list refreshes itself shortly before they expire.
@Riverpod(retry: listingRetry)
Future<List<PhotoOutput>> listingPhotos(Ref ref, String id) async {
  final photos =
      (await ref.watch(campusApiProvider).photos.listingPhotos(listingId: id))
          .items;
  if (photos.isNotEmpty) {
    final expires = photos
        .map((photo) => photo.expiresAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    // A skewed device clock may see the links as expired already; refetching
    // would not help then, so the list stays until the next refresh.
    final left = expires.difference(clock.now()) * 0.9;
    if (left > Duration.zero) {
      final timer = Timer(left, ref.invalidateSelf);
      ref.onDispose(timer.cancel);
    }
  }
  return photos;
}

PageListingOutput _cacheableFeed(PageListingOutput page) => PageListingOutput(
  items: [
    for (final item in page.items)
      if (affiliationKind(item.visibility) == null) item,
  ],
  nextPage: page.nextPage,
);

/// The current request, reservation, or offer awaiting either party.
InteractionOutput? activeListingInteraction(
  Iterable<InteractionOutput> items,
) => items
    .where(
      (item) =>
          item.status == InteractionStatus.pending ||
          item.status == InteractionStatus.accepted,
    )
    .firstOrNull;

/// A participation row as the plain interaction shared with other views.
InteractionOutput asInteraction(ParticipationOutput item) =>
    InteractionOutput.fromJson(item.toJson());

/// Refresh every affected view after a successful mutation.
void refreshListings(WidgetRef ref) => _refreshListingViews(ref.invalidate);

void _refreshListingViews(void Function(ProviderOrFamily) invalidate) {
  invalidate(listingGroupChatProvider);
  invalidate(chatDialogsProvider);
  invalidate(listingFeedProvider);
  invalidate(listingProvider);
  invalidate(myListingsProvider);
  invalidate(myParticipationProvider);
  invalidate(favoritesProvider);
  invalidate(incomingProvider);
  invalidate(listingPhotosProvider);
  invalidate(interactionReasonProvider);
  invalidate(listingParticipationProvider);
  invalidate(interactionTimelineProvider);
  invalidate(meetingInteractionProvider);
  invalidate(myWaitlistProvider);
  invalidate(myWaitlistEntryProvider);
  invalidate(waitlistEntryByIdProvider);
  invalidate(myPurchaseShareProvider);
  invalidate(purchaseCompositionProvider);
  invalidate(purchasePaymentProvider);
  invalidate(purchasePriceChangeProvider);
  invalidate(exchangeOffersProvider);
}

/// Every offer of an exchange listing: all of them for the author, only the
/// caller's own offer otherwise (the server decides).
final exchangeOffersProvider = FutureProvider.autoDispose
    .family<List<InteractionOutput>, String>((ref, listingId) async {
      final page = await ref
          .watch(campusApiProvider)
          .listings
          .exchangeOffers(listingId: listingId);
      return page.items;
    }, retry: listingRetry);

/// Refresh interaction rows after a completion without refetching the listing
/// itself: a screen that still shows the agreed time keeps its time zone even
/// when the network drops right after the mutation.
void refreshInteractionLists(WidgetRef ref) =>
    invalidateInteractionLists(ref.invalidate);

void invalidateInteractionLists(void Function(ProviderOrFamily) invalidate) {
  invalidate(myListingsProvider);
  invalidate(myParticipationProvider);
  invalidate(incomingProvider);
  invalidate(interactionReasonProvider);
  invalidate(listingParticipationProvider);
  invalidate(interactionTimelineProvider);
  invalidate(meetingInteractionProvider);
}

/// The latest reason why an interaction was rejected, cancelled or closed;
/// the reason itself is written on the closing event.
final interactionReasonProvider = FutureProvider.autoDispose
    .family<String?, (String, String)>((ref, ids) async {
      final api = ref.watch(campusApiProvider).listings;
      String? cursor;
      String? reason;
      do {
        final page = await api.interactionEvents(
          listingId: ids.$1,
          interactionId: ids.$2,
          cursor: cursor,
        );
        for (final event in page.items) {
          if (event.reason == null) continue;
          if (event.status == 'rejected' || event.status == 'cancelled') {
            reason = event.reason;
          }
        }
        cursor = page.nextPage;
      } while (cursor != null);
      return reason;
    }, retry: listingRetry);

/// The API exposes participation by account; collect matching rows across pages.
final listingParticipationProvider = FutureProvider.autoDispose
    .family<List<InteractionOutput>, String>((ref, id) async {
      if (!ref.watch(networkStatusProvider)) {
        final page = await ref.watch(myParticipationProvider.future);
        return page.page.items
            .where((item) => item.listingId == id)
            .map(asInteraction)
            .toList();
      }
      final api = ref.watch(campusApiProvider).listings;
      final items = <InteractionOutput>[];
      String? cursor;
      do {
        final page = await api.myReservations(cursor: cursor);
        items.addAll(
          page.items.where((item) => item.listingId == id).map(asInteraction),
        );
        cursor = page.nextPage;
      } while (cursor != null);
      return items;
    }, retry: listingRetry);

final listingPublisherProvider = Provider(ListingPublisher.new);

class ListingPublisher {
  ListingPublisher(this._ref);

  final Ref _ref;

  Future<void> publishSkill(SkillInput body, {Options? options}) async {
    await _ref
        .read(campusApiProvider)
        .listings
        .publishSkill(body: body, options: options);
    if (_ref.mounted) _refreshListingViews(_ref.invalidate);
  }

  Future<void> publishHelpRequest(
    HelpRequestInput body, {
    Options? options,
  }) async {
    await _ref
        .read(campusApiProvider)
        .listings
        .publishHelpRequest(body: body, options: options);
    if (_ref.mounted) _refreshListingViews(_ref.invalidate);
  }

  Future<void> publishHelpDraft(
    String id,
    HelpDraftPublicationInput body, {
    required Options options,
    required CancelToken cancelToken,
  }) async {
    await _ref
        .read(campusApiProvider)
        .listings
        .publishHelpDraft(
          listingId: id,
          body: body,
          options: options,
          cancelToken: cancelToken,
        );
    if (_ref.mounted && !cancelToken.isCancelled) {
      _ref.invalidate(listingProvider(id));
      _refreshListingViews(_ref.invalidate);
    }
  }

  Future<void> edit(String id, ListingEdit body) async {
    await _ref
        .read(campusApiProvider)
        .listings
        .editListing(listingId: id, body: body);
    if (_ref.mounted) {
      _ref.invalidate(listingProvider(id));
      _refreshListingViews(_ref.invalidate);
    }
  }
}

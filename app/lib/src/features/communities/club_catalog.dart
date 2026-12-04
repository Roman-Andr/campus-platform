import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/generated/community_pages/community_pages_client.dart';

typedef ClubCatalogQuery = ({String search, ClubOrder order});

const clubSearchDelay = Duration(milliseconds: 300);

final clubCatalogProvider = AsyncNotifierProvider.autoDispose
    .family<ClubCatalog, PageClubCard, ClubCatalogQuery>(ClubCatalog.new);

class ClubCatalog extends AsyncNotifier<PageClubCard> {
  ClubCatalog(this.query);

  final ClubCatalogQuery query;
  late CancelToken _cancel;

  @override
  Future<PageClubCard> build() {
    final cancel = _cancel = CancelToken();
    ref.onDispose(cancel.cancel);
    return _fetch(ref.watch(campusApiProvider).communityPages, cancel);
  }

  Future<PageClubCard> _fetch(
    CommunityPagesClient client,
    CancelToken cancel, {
    String? cursor,
  }) => client.listClubs(
    q: query.search,
    orderBy: query.order,
    cursor: cursor,
    cancelToken: cancel,
  );

  Future<void> loadNext() async {
    final current = state.value;
    final cursor = current?.nextPage;
    if (current == null || state.isLoading || cursor == null) return;
    final cancel = _cancel;
    try {
      final next = await _fetch(
        ref.read(campusApiProvider).communityPages,
        cancel,
        cursor: cursor,
      );
      if (!ref.mounted || cancel.isCancelled) return;
      final seen = {for (final club in current.items) club.id};
      state = AsyncData(
        PageClubCard(
          items: [
            ...current.items,
            ...next.items.where((club) => seen.add(club.id)),
          ],
          nextPage: next.nextPage,
        ),
      );
    } on DioException catch (_) {
      if (!cancel.isCancelled) rethrow;
    }
  }
}

final clubSuggestionsProvider = FutureProvider.autoDispose.family((
  ref,
  String name,
) async {
  final cancel = CancelToken();
  ref.onDispose(cancel.cancel);
  final client = ref.watch(campusApiProvider).communityPages;
  await Future<void>.delayed(clubSearchDelay);
  if (cancel.isCancelled) return <SimilarClub>[];
  return (await client.listClubSuggestions(
    name: name,
    cancelToken: cancel,
  )).items;
});

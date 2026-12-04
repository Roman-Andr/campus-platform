import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/auth/auth_session.dart';
import '../../core/design_system/components/components.dart';
import '../../core/l10n/l10n.dart';
import '../../core/router/app_router.dart';
import '../campus_reference/reference_screen.dart';
import '../forum/forum_screens.dart';
import '../listings/presentation/components/discovery_pagination.dart';

typedef CampusSearchQuery = ({
  CampusSearchScope scope,
  String text,
  String language,
});

final campusSearchProvider = AsyncNotifierProvider.autoDispose
    .family<CampusSearchResults, PageCampusSearchHit, CampusSearchQuery>(
      CampusSearchResults.new,
      retry: (_, _) => null,
    );

class CampusSearchResults extends AsyncNotifier<PageCampusSearchHit> {
  CampusSearchResults(this.query);

  final CampusSearchQuery query;
  Object? _loadingMore;

  @override
  Future<PageCampusSearchHit> build() async {
    _loadingMore = null;
    final status = ref.watch(authStatusProvider.select((state) => state.value));
    if (status != AuthenticationStatus.authenticated) {
      return const PageCampusSearchHit(items: [], nextPage: null);
    }
    return ref
        .watch(campusApiProvider)
        .campusSearch
        .searchCampus(scope: query.scope, q: query.text);
  }

  Future<void> more() async {
    final current = state.asData?.value;
    final cursor = current?.nextPage;
    if (_loadingMore != null || current == null || cursor == null) return;
    final request = _loadingMore = Object();
    try {
      final next = await ref
          .read(campusApiProvider)
          .campusSearch
          .searchCampus(scope: query.scope, q: query.text, cursor: cursor);
      if (!ref.mounted || _loadingMore != request) return;
      state = AsyncData(
        PageCampusSearchHit(
          items: [...current.items, ...next.items],
          nextPage: next.nextPage,
        ),
      );
    } finally {
      if (_loadingMore == request) _loadingMore = null;
    }
  }
}

class CampusSearchResultsView extends ConsumerWidget {
  const CampusSearchResultsView({required this.query, super.key});

  final CampusSearchQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final provider = campusSearchProvider(query);
    return ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => Center(
            child: CircularProgressIndicator(
              semanticsLabel: l.discoveryLoading,
            ),
          ),
          error: (error, _) => InlineNotice(
            message: apiFailureMessage(l, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () => ref.invalidate(provider),
              child: Text(l.errorRetry),
            ),
          ),
          data: (data) => data.items.isEmpty
              ? StatePanel(
                  title: l.campusSearchEmpty,
                  description: l.discoveryEmptyResults,
                  icon: Icons.search_off,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final hit in data.items)
                      ListTile(
                        title: Text(hit.title),
                        subtitle: Text(
                          query.scope == CampusSearchScope.reference
                              ? '${hit.topicId == null ? l.campusReferenceOfficial : l.campusReferenceCommunity}\n${hit.snippet}'
                              : hit.snippet,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => context.push(_destination(hit)),
                      ),
                    if (data.nextPage != null)
                      DiscoveryPagination(
                        loadMore: () => ref.read(provider.notifier).more(),
                      ),
                  ],
                ),
        );
  }

  String _destination(CampusSearchHit hit) {
    if (hit.topicId case final topicId?) return forumTopicPath(topicId);
    if (query.scope == CampusSearchScope.skills) {
      return AppRoutes.userProfileOf(hit.id);
    }
    return '$campusReferencePath/fragments/${Uri.encodeComponent(hit.id)}';
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../home/presentation/home_screen.dart';
import '../domain/saved_search.dart';
import 'saved_search_actions.dart';

final _savedSearchProvider = FutureProvider.autoDispose.family(
  (ref, String id) =>
      ref.watch(campusApiProvider).savedSearches.getSavedSearch(searchId: id),
  retry: (_, _) => null,
);

enum _SearchAction { rename, delete }

class SavedSearchesScreen extends ConsumerWidget {
  const SavedSearchesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final searches = ref.watch(savedSearchesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.savedSearchesTitle)),
      body: SafeArea(
        child: searches.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => _SearchError(
            error: error,
            retry: () => ref.invalidate(savedSearchesProvider),
          ),
          data: (value) => value.items.isEmpty
              ? Center(
                  child: StatePanel(
                    title: l.savedSearchesTitle,
                    description: l.savedSearchEmpty,
                    icon: Icons.bookmark_border,
                  ),
                )
              : ListView.builder(
                  itemCount: value.items.length,
                  itemBuilder: (context, index) {
                    final item = value.items[index];
                    return ListTile(
                      title: Text(item.name),
                      leading: const Icon(Icons.bookmark_border),
                      onTap: () =>
                          context.push(AppRoutes.savedSearchOf(item.id)),
                      trailing: PopupMenuButton<_SearchAction>(
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: _SearchAction.rename,
                            child: Text(l.savedSearchRename),
                          ),
                          PopupMenuItem(
                            value: _SearchAction.delete,
                            child: Text(l.savedSearchDelete),
                          ),
                        ],
                        onSelected: (action) =>
                            _edit(context, ref, item, action),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    SavedSearchOutput item,
    _SearchAction action,
  ) async {
    final l = context.l10n;
    try {
      switch (action) {
        case _SearchAction.rename:
          final name = await askSavedSearchName(
            context,
            title: l.savedSearchRename,
            initialName: item.name,
          );
          if (name == null || !context.mounted) return;
          await ref
              .read(campusApiProvider)
              .savedSearches
              .renameSavedSearch(
                searchId: item.id,
                body: SavedSearchName(name: name),
              );
        case _SearchAction.delete:
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: Text(l.savedSearchDeleteConfirm),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(
                    MaterialLocalizations.of(dialog).cancelButtonLabel,
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(l.savedSearchDelete),
                ),
              ],
            ),
          );
          if (confirmed != true || !context.mounted) return;
          await ref
              .read(campusApiProvider)
              .savedSearches
              .deleteSavedSearch(searchId: item.id);
      }
      if (context.mounted) {
        ref.invalidate(savedSearchesProvider);
        ref.invalidate(_savedSearchProvider(item.id));
      }
    } on Object catch (error) {
      if (context.mounted) {
        showSavedSearchMessage(context, apiFailureMessage(l, error));
      }
    }
  }
}

class SavedSearchFeedScreen extends ConsumerWidget {
  const SavedSearchFeedScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final search = ref.watch(_savedSearchProvider(id));
    return search.when(
      data: (item) => HomeScreen(
        key: ValueKey(id),
        title: item.name,
        initialArea: item.filters.area,
        items: item.filters.catalog?.toJson() == ListingCatalog.items.toJson(),
        initialSelection: savedFeedQuery(item.filters),
      ),
      error: (error, _) => Scaffold(
        appBar: AppBar(title: Text(context.l10n.savedSearchesTitle)),
        body: _SearchError(
          error: error,
          retry: () => ref.invalidate(_savedSearchProvider(id)),
        ),
      ),
      loading: () => Scaffold(
        appBar: AppBar(title: Text(context.l10n.savedSearchesTitle)),
        body: const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class _SearchError extends StatelessWidget {
  const _SearchError({required this.error, required this.retry});

  final Object error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: CampusSpace.page,
    child: InlineNotice(
      message: apiFailureMessage(context.l10n, error),
      tone: NoticeTone.error,
      action: TextButton(
        onPressed: retry,
        child: Text(context.l10n.errorRetry),
      ),
    ),
  );
}

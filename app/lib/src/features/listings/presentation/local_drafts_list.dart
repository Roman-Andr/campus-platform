import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/assistant_listing_seed.dart';
import '../application/listings.dart';
import '../data/item_draft_store.dart';
import 'components/service_editor_draft.dart';
import 'create_listing_screen.dart';
import 'help_screen.dart';
import 'publication_screen.dart';
import 'skill_screen.dart';
import 'status_labels.dart';

final _localDraftsProvider = StreamProvider.autoDispose((ref) async* {
  final status = ref.watch(authStatusProvider).value;
  final store = ref.watch(itemDraftStoreProvider);
  if (status != AuthenticationStatus.authenticated ||
      store is! DriftItemDraftStore) {
    return;
  }
  final owner = await ref.watch(authStorageProvider).cacheNamespace();
  await for (final entries in store.watchDrafts(owner)) {
    yield (owner, entries);
  }
});

class LocalDraftsList extends ConsumerWidget {
  const LocalDraftsList({super.key});

  static const _createRoutes = {
    'giveaway': '/giveaway/new',
    'exchange': '/exchange/new',
    'loan': '/loan/new',
    'event': '/event/new',
    'ride': '/ride/new',
    'publication': '/publication/new',
    'purchase': '/purchase/new',
    'lost_and_found': '/lost-and-found/new',
    'help': '/help/new',
    'skill': '/skills/new',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drafts = ref.watch(_localDraftsProvider);
    final l = context.l10n;
    return switch (drafts) {
      AsyncError() => InlineNotice(message: l.itemDraftReadFailed),
      AsyncData(value: (final owner, final entries)) when entries.isNotEmpty =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeading(title: l.localListingDrafts),
            for (final draft in entries)
              if (draft.entry.split('/') case [final kind, ...final ids]
                  when _createRoutes.containsKey(kind))
                ListTile(
                  key: ValueKey('local-draft-${draft.entry}'),
                  title: Text(
                    draft.title.isEmpty
                        ? listingKindName(l, kind)
                        : draft.title,
                  ),
                  subtitle: draft.title.isEmpty
                      ? null
                      : Text(listingKindName(l, kind)),
                  onTap: () async {
                    final id = ids.firstOrNull;
                    if (id == null) {
                      await context.push<void>(_createRoutes[kind]!);
                    } else if (ids case ['assistant', final actionId]) {
                      await context.push<void>(
                        AssistantListingSeed.route(kind, actionId),
                      );
                    } else if (kind == 'event' || kind == 'ride') {
                      await context.push<void>(
                        '/event/${Uri.encodeComponent(id)}/edit',
                      );
                    } else {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => _LocalListingEdit(id: id, kind: kind),
                        ),
                      );
                    }
                  },
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: l.itemDraftDiscard,
                    onPressed: () async {
                      if (!await confirmDiscardServiceDraft(context) ||
                          !context.mounted) {
                        return;
                      }
                      try {
                        await ref
                            .read(itemDraftStoreProvider)
                            .remove(owner, draft.entry);
                        ref.invalidate(
                          itemDraftSessionProvider((
                            draft.entry,
                            'create-actions',
                          )),
                        );
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(l.itemDraftWriteFailed)),
                          );
                        }
                      }
                    },
                  ),
                ),
          ],
        ),
      _ => const SizedBox.shrink(),
    };
  }
}

class _LocalListingEdit extends ConsumerWidget {
  const _LocalListingEdit({required this.id, required this.kind});
  final String id;
  final String kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = listingProvider(id);
    return ref
        .watch(provider)
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(
            appBar: AppBar(),
            body: ApiErrorView(
              error: error,
              onRetry: () => ref.invalidate(provider),
            ),
          ),
          data: (ListingOutput listing) => switch (kind) {
            'skill' => CreateSkillScreen(initial: listing),
            'help' when listing.status == ListingStatus.draft => Scaffold(
              appBar: AppBar(),
              body: HelpDraftOwnerActions(
                key: ValueKey(listing.id),
                listing: listing,
              ),
            ),
            'help' => CreateHelpScreen(initial: listing),
            'publication' => CreatePublicationScreen(initial: listing),
            _ => CreateListingScreen(initial: listing, kind: kind),
          },
        );
  }
}

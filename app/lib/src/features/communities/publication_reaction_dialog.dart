import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_session.dart';
import '../../core/l10n/l10n.dart';
import 'publication_reaction_api.dart';
import 'publication_reaction_strip.dart';

/// Only an explicit tap opens this exact publication. List rows do not fetch
/// reaction counts, and the host authoritatively retires the dialog on change.
Future<void> openPublicationReactions<T>({
  required BuildContext context,
  required WidgetRef ref,
  required ProviderListenable<AsyncValue<T>> source,
  required bool Function(T) stillPresent,
  required String publicationId,
  String? pageId,
}) async {
  final origin = ModalRoute.of(context);
  final storage = ref.read(authStorageProvider);
  final owner = storage.current?.sessionIdentity;
  if (owner == null || origin?.isCurrent != true) return;

  bool current() {
    if (!context.mounted ||
        origin?.isActive != true ||
        !identical(storage.current?.sessionIdentity, owner) ||
        ref.read(authStatusProvider).value !=
            AuthenticationStatus.authenticated) {
      return false;
    }
    final snapshot = ref.read(source).asData;
    return snapshot != null && stillPresent(snapshot.value);
  }

  if (!current()) return;
  final scope = pageId == null
      ? PublicationReactionScope.forumTopic(
          publicationId: publicationId,
          owner: owner,
        )
      : PublicationReactionScope.pagePost(
          pageId: pageId,
          publicationId: publicationId,
          owner: owner,
        );
  final api = PublicationReactionApi(ref.read(campusApiProvider));
  final changes = StreamController<void>.broadcast();
  void changed() {
    if (!changes.isClosed) changes.add(null);
  }

  final identity = storage.sessionIdentityChanges.listen((_) => changed());
  final auth = ref.listenManual(authStatusProvider, (_, _) => changed());
  final view = ref.listenManual(source, (_, _) => changed());
  try {
    await showDialog<void>(
      context: context,
      builder: (context) {
        final l = context.l10n;
        return AlertDialog(
          title: Text(l.publicationReactionsTitle),
          scrollable: true,
          content: PublicationReactionStrip(
            scope: scope,
            kinds: _catalog(l),
            sourceIsCurrent: current,
            sourceChanges: changes.stream,
            read: api.read,
            setReaction: api.set,
            readOnOpen: true,
            labels: (
              load: l.publicationReactionsLoad,
              retry: l.errorRetry,
              failed: l.publicationReactionsError,
              uncertain: l.publicationReactionsUncertain,
              refreshFailed: l.publicationReactionsRefreshFailed,
              unavailable: l.publicationReactionsUnavailable,
              count: l.publicationReactionCount,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        );
      },
    );
  } finally {
    view.close();
    auth.close();
    await identity.cancel();
    await changes.close();
  }
}

List<PublicationReactionChoice> _catalog(AppLocalizations l) => [
  (code: 'like', label: l.publicationReactionLike, glyph: '👍'),
  (code: 'love', label: l.publicationReactionLove, glyph: '❤️'),
  (code: 'laugh', label: l.publicationReactionLaugh, glyph: '😂'),
  (code: 'wow', label: l.publicationReactionWow, glyph: '😮'),
  (code: 'sad', label: l.publicationReactionSad, glyph: '😢'),
];

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/generated/campus_api.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../listings/application/listings.dart';
import '../../profile/application/my_profile.dart';
import '../application/privacy.dart';
import '../domain/privacy.dart';
import 'privacy_labels.dart';

/// The signed-in user's blacklist, loaded from the server.
///
/// A row disappears only after the server confirms the unblock; a failed
/// request leaves it visible and shows a localized error. The retry of a
/// failed unblock reuses its idempotency key.
class BlockedUsersScreen extends ConsumerStatefulWidget {
  const BlockedUsersScreen({super.key});

  @override
  ConsumerState<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends ConsumerState<BlockedUsersScreen> {
  final _scroll = ScrollController();
  final _unblockKeys = <String, String>{};
  String? _busyId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.extentAfter >= 240) return;
    final state = ref.read(blockedUsersProvider).value;
    // A failed page is retried by the explicit footer action, not by every
    // scroll notification; otherwise a broken connection would hammer the
    // server while the spinner stays on screen.
    if (state == null || state.moreError != null) return;
    unawaited(ref.read(blockedUsersProvider.notifier).more());
  }

  Future<void> _refresh() async {
    try {
      await ref.read(blockedUsersProvider.notifier).refresh();
      if (mounted) setState(() => _error = null);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = privacyFailureMessage(context.l10n, error));
      }
    }
  }

  Future<void> _unblock(BlockedUserOutput entry) async {
    if (_busyId != null) return;
    final key = _unblockKeys.putIfAbsent(entry.id, () => const Uuid().v7());
    setState(() {
      _busyId = entry.id;
      _error = null;
    });
    try {
      await ref
          .read(blockedUsersProvider.notifier)
          .unblock(entry.id, idempotencyKey: key);
      if (!mounted) return;
      _unblockKeys.remove(entry.id);
      refreshListings(ref);
      setState(() => _error = null);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = privacyFailureMessage(context.l10n, error));
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final blocked = ref.watch(blockedUsersProvider);
    final signedIn = ref.watch(myProfileProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.blockedUsersTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: switch (blocked) {
              AsyncValue(value: final state?) => _list(state, signedIn),
              AsyncValue(:final error?) => ApiErrorView(
                error: error,
                message: privacyFailureMessage,
                onRetry: () => ref.invalidate(blockedUsersProvider),
              ),
              _ => const CircularProgressIndicator(),
            },
          ),
        ),
      ),
    );
  }

  Widget _list(BlockedUsersState state, UserOutput? signedIn) {
    final l10n = context.l10n;
    final hasMore = state.nextPage != null;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error case final error?) ...[
          InlineNotice(
            key: const Key('blocked-error'),
            message: error,
            tone: NoticeTone.error,
          ),
          const SizedBox(height: CampusSpace.sm),
        ],
        if (state.items.isEmpty)
          StatePanel(
            key: const Key('blocked-empty'),
            title: l10n.blockedUsersEmpty,
            description: l10n.blockedUsersHint,
            icon: Icons.shield_outlined,
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: CampusSpace.md),
            child: Text(l10n.blockedUsersHint),
          ),
      ],
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        key: const Key('blocked-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: CampusSpace.page,
        controller: state.items.isEmpty ? null : _scroll,
        itemCount: 1 + state.items.length + (hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) return summary;
          if (index > state.items.length) return _moreFooter(state);
          final entry = state.items[index - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: CampusSpace.sm),
            child: _BlockedUserCard(
              key: ValueKey('blocked-user-${entry.id}'),
              actionKey: ValueKey('blocked-unblock-${entry.id}'),
              name: blockedUserName(entry),
              accountLabel: blockedAccountLabel(l10n, entry.accountType),
              blockedAt: l10n.blockedUsersBlockedAt(
                blockedAtText(entry.blockedAt, signedIn, l10n),
              ),
              busy: _busyId == entry.id,
              onUnblock: _busyId == null
                  ? () => unawaited(_unblock(entry))
                  : null,
            ),
          );
        },
      ),
    );
  }

  /// The end of the loaded list: an explicit next-page action, a spinner
  /// while the page is on its way, or a localized error with a retry.
  Widget _moreFooter(BlockedUsersState state) {
    final l10n = context.l10n;
    final error = state.moreError;
    if (error != null) {
      return InlineNotice(
        key: const Key('blocked-more-error'),
        message: privacyFailureMessage(l10n, error),
        tone: NoticeTone.error,
        action: TextButton(
          key: const Key('blocked-more-retry'),
          onPressed: () =>
              unawaited(ref.read(blockedUsersProvider.notifier).more()),
          child: Text(l10n.errorRetry),
        ),
      );
    }
    if (!state.loadingMore) {
      return Padding(
        padding: const EdgeInsets.all(CampusSpace.sm),
        child: TextButton(
          key: const Key('blocked-more'),
          onPressed: () =>
              unawaited(ref.read(blockedUsersProvider.notifier).more()),
          child: Text(l10n.blockedUsersMore),
        ),
      );
    }
    return const Padding(
      key: Key('blocked-more-loading'),
      padding: CampusSpace.page,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class _BlockedUserCard extends StatelessWidget {
  const _BlockedUserCard({
    required this.actionKey,
    required this.name,
    required this.accountLabel,
    required this.blockedAt,
    required this.busy,
    required this.onUnblock,
    super.key,
  });

  final Key actionKey;
  final String name;
  final String accountLabel;
  final String blockedAt;
  final bool busy;
  final VoidCallback? onUnblock;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: ExcludeSemantics(
            child: CircleAvatar(
              child: Text(
                name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              ),
            ),
          ),
          title: Text(name),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(accountLabel), Text(blockedAt)],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
          child: TextButton(
            key: actionKey,
            onPressed: onUnblock,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy) ...[
                  SizedBox.square(
                    dimension: CampusSpace.md,
                    child: CampusMotion.reduced(context)
                        ? const Icon(Icons.hourglass_top, size: CampusSpace.md)
                        : const CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: CampusSpace.sm),
                ],
                Flexible(child: Text(context.l10n.blockedUsersUnblock)),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

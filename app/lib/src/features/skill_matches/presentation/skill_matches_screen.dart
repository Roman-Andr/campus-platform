import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../chat/presentation/chat_actions.dart';
import '../../listings/presentation/components/discovery_pagination.dart';
import '../application/skill_matches.dart';

class SkillMatchesPreview extends ConsumerWidget {
  const SkillMatchesPreview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(skillMatchesProvider(true)).asData?.value;
    if (page == null || page.items.isEmpty) return const SizedBox.shrink();

    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          title: l10n.skillMatchesTitle,
          action: TextButton(
            onPressed: () => context.push(AppRoutes.skillMatches),
            child: Text(l10n.skillMatchesAll),
          ),
        ),
        for (final match in page.items)
          _SkillMatchCard(
            key: ValueKey(match.id),
            match: match,
            onHide: ref.read(hideSkillMatchProvider),
          ),
      ],
    );
  }
}

class SkillMatchesScreen extends ConsumerWidget {
  const SkillMatchesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final provider = skillMatchesProvider(false);
    final matches = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.skillMatchesAll)),
      body: matches.when(
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            ApiErrorView(error: error, onRetry: () => ref.invalidate(provider)),
        data: (page) => SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(skillMatchesProvider(true));
              ref.invalidate(provider);
              try {
                await ref.read(provider.future);
              } on Object {
                // The async state renders the latest request error.
              }
            },
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(CampusSpace.md),
              itemCount: page.items.isEmpty
                  ? 1
                  : page.items.length + (page.nextPage == null ? 0 : 1),
              itemBuilder: (context, index) {
                if (page.items.isEmpty) {
                  return Center(child: Text(l10n.skillMatchesEmpty));
                }
                if (index == page.items.length) {
                  return DiscoveryPagination(
                    loadMore: ref.read(provider.notifier).more,
                  );
                }
                final match = page.items[index];
                return _SkillMatchCard(
                  key: ValueKey(match.id),
                  match: match,
                  onHide: ref.read(hideSkillMatchProvider),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SkillMatchCard extends StatefulWidget {
  const _SkillMatchCard({required this.match, required this.onHide, super.key});

  final SkillMatchOutput match;
  final Future<void> Function(String) onHide;

  @override
  State<_SkillMatchCard> createState() => _SkillMatchCardState();
}

class _SkillMatchCardState extends State<_SkillMatchCard> {
  bool _hiding = false;

  Future<void> _hide() async {
    setState(() => _hiding = true);
    try {
      await widget.onHide(widget.match.id);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(apiFailureMessage(context.l10n, error))),
      );
    } finally {
      if (mounted) setState(() => _hiding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final match = widget.match;
    final name = '${match.firstName} ${match.lastName}'.trim();
    String skillLabel(SkillMatchTagOutput tag) {
      final viewerTagName = tag.viewerTagName;
      return viewerTagName == null
          ? tag.name
          : l10n.skillMatchesSimilar(tag.name, viewerTagName);
    }

    final can = match.can.map(skillLabel).join(', ');
    final wants = match.wants.map(skillLabel).join(', ');
    final avatar = match.avatarUrl;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: CampusAvatar(
              label: name,
              image: avatar == null ? null : NetworkImage(avatar),
            ),
            title: Text(name),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.userProfileOf(match.id)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: CampusSpace.xs,
              children: [
                Text(l10n.skillMatchesCan(can)),
                Text(l10n.skillMatchesWants(wants)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CampusSpace.sm),
            child: Wrap(
              spacing: CampusSpace.sm,
              children: [
                ListingChatButton(recipientId: match.id),
                TextButton(
                  onPressed: _hiding ? null : () => unawaited(_hide()),
                  child: Text(l10n.skillMatchesHide),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import 'profile_layout.dart';

class ProfileBadgesSection extends StatelessWidget {
  const ProfileBadgesSection({
    required this.badges,
    this.progress = const [],
    super.key,
  });

  final List<BadgeOutput> badges;
  final List<BadgeProgressOutput> progress;

  @override
  Widget build(BuildContext context) {
    if (badges.isEmpty && progress.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    return ProfileSurface(
      title: l10n.profileBadges,
      icon: Icons.emoji_events_outlined,
      children: [
        if (badges.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final badge in badges)
                Tooltip(
                  message: badge.description,
                  child: Chip(label: Text(badge.name)),
                ),
            ],
          ),
        if (progress.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(l10n.profileBadgeProgress),
            children: [
              for (final badge in progress)
                ListTile(
                  title: Text(badge.name),
                  subtitle: Text(
                    badge.blockedByNoShows == true
                        ? l10n.profileBadgeBlockedByNoShows
                        : badge.description,
                  ),
                  trailing: Text(
                    l10n.profileBadgeCount(badge.current, badge.target),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

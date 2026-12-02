import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/domain/feed.dart';

class DiscoveryTiles extends StatelessWidget {
  const DiscoveryTiles({
    required this.onThings,
    required this.onKind,
    super.key,
  });

  final VoidCallback onThings;
  final ValueChanged<FeedKind> onKind;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns =
            constraints.maxWidth >= CampusGeometry.target * 5 &&
            MediaQuery.textScalerOf(context).scale(CampusSpace.md) <=
                CampusSpace.lg;
        final tileWidth = twoColumns
            ? (constraints.maxWidth - CampusSpace.sm) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: CampusSpace.sm,
          runSpacing: CampusSpace.sm,
          children: [
            SizedBox(
              width: tileWidth,
              child: _DiscoveryTile(
                key: const Key('discovery-things'),
                label: l.discoveryThings,
                icon: Icons.inventory_2_outlined,
                onTap: onThings,
                featured: true,
              ),
            ),
            for (final (kind, label, icon) in [
              (FeedKind.skill, l.discoverySkills, Icons.school_outlined),
              (
                FeedKind.help,
                l.discoveryHelp,
                Icons.volunteer_activism_outlined,
              ),
              (FeedKind.event, l.discoveryEvents, Icons.event_outlined),
              (
                FeedKind.purchase,
                l.discoveryPurchases,
                Icons.shopping_bag_outlined,
              ),
            ])
              SizedBox(
                width: kind == FeedKind.purchase
                    ? constraints.maxWidth
                    : tileWidth,
                child: _DiscoveryTile(
                  key: ValueKey('discovery-${kind.name}'),
                  label: label,
                  icon: icon,
                  onTap: () => onKind(kind),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DiscoveryTile extends StatelessWidget {
  const _DiscoveryTile({
    required this.label,
    required this.icon,
    required this.onTap,
    this.featured = false,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = featured
        ? colors.onPrimaryContainer
        : colors.onSecondaryContainer;
    return Card(
      margin: EdgeInsets.zero,
      color: featured ? colors.primaryContainer : colors.secondaryContainer,
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: CampusGeometry.target),
            child: Padding(
              padding: CampusSpace.page,
              child: Row(
                children: [
                  ExcludeSemantics(child: Icon(icon, color: foreground)),
                  const SizedBox(width: CampusSpace.sm),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

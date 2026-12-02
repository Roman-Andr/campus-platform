import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/home/presentation/create_actions_sheet.dart';
import '../design_system/components/components.dart';
import '../design_system/foundations/tokens.dart';
import '../l10n/l10n.dart';
import 'destinations.dart';

/// Presentation container; go_router owns the independent branch navigators.
class AppShell extends StatelessWidget {
  const AppShell({required this.navigationShell, super.key});
  final StatefulNavigationShell navigationShell;

  Future<void> _create(BuildContext context) async {
    final location = await showCampusSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: CreateActionsSheet(
          onChoose: (location) => Navigator.of(sheetContext).pop(location),
        ),
      ),
    );
    if (location != null && context.mounted) {
      unawaited(context.push<void>(location));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const destinations = CampusDestination.values;
    final index = navigationShell.currentIndex;
    final colors = Theme.of(context).colorScheme;
    Widget destination(CampusDestination item) => Expanded(
      child: Semantics(
        key: ValueKey('shell-${item.name}'),
        selected: index == item.index,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
            minimumSize: const Size(0, CampusGeometry.target),
            foregroundColor: index == item.index
                ? colors.onSecondaryContainer
                : null,
            backgroundColor: index == item.index
                ? colors.secondaryContainer
                : null,
          ),
          onPressed: () => navigationShell.goBranch(item.index),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(index == item.index ? item.selectedIcon : item.icon),
              Text(item.label(l10n), textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= CampusGeometry.railBreakpoint;
        return Scaffold(
          body: Row(
            children: [
              if (wide)
                NavigationRail(
                  scrollable: true,
                  selectedIndex: index,
                  onDestinationSelected: navigationShell.goBranch,
                  labelType: MediaQuery.textScalerOf(context).scale(14) > 20
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  leading: FilledButton(
                    key: const Key('shell-create'),
                    onPressed: () => _create(context),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.add),
                        Text(l10n.shellCreate, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                  destinations: [
                    for (final item in destinations)
                      NavigationRailDestination(
                        icon: Tooltip(
                          key: ValueKey('shell-${item.name}'),
                          message: item.label(l10n),
                          excludeFromSemantics: true,
                          child: Icon(item.icon),
                        ),
                        selectedIcon: Tooltip(
                          key: ValueKey('shell-${item.name}'),
                          message: item.label(l10n),
                          excludeFromSemantics: true,
                          child: Icon(item.selectedIcon),
                        ),
                        label: Text(item.label(l10n)),
                      ),
                  ],
                ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: CampusGeometry.readingWidth,
                    ),
                    child: SizedBox.expand(child: navigationShell),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : Material(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.all(CampusSpace.xs),
                      child: Row(
                        children: [
                          destination(destinations[0]),
                          destination(destinations[1]),
                          Expanded(
                            child: _CompactCreateButton(
                              label: l10n.shellCreate,
                              onPressed: () => _create(context),
                            ),
                          ),
                          destination(destinations[2]),
                          destination(destinations[3]),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _CompactCreateButton extends StatelessWidget {
  const _CompactCreateButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: TextButton(
        key: const Key('shell-create'),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
          minimumSize: const Size(0, CampusGeometry.target),
          foregroundColor: colors.onSurface,
        ),
        onPressed: onPressed,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(
                color: colors.primary,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: CampusSpace.sm),
                child: Icon(Icons.add, color: colors.onPrimary),
              ),
            ),
            Text(
              label,
              style: theme.textTheme.labelMedium,
              textAlign: TextAlign.center,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

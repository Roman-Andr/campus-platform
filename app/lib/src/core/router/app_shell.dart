import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/home/presentation/create_actions_sheet.dart';
import '../design_system/components/components.dart';
import '../design_system/foundations/tokens.dart';
import '../l10n/l10n.dart';
import 'compact_navigation_bar.dart';
import 'destinations.dart';

/// Presentation container; go_router owns the independent branch navigators.
class AppShell extends StatelessWidget {
  const AppShell({required this.navigationShell, this.statusBanner, super.key});
  final StatefulNavigationShell navigationShell;
  final Widget? statusBanner;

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
    final banner = statusBanner;
    final l10n = context.l10n;
    const destinations = CampusDestination.values;
    final index = navigationShell.currentIndex;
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
                    child: SafeArea(
                      top: banner != null,
                      bottom: false,
                      left: false,
                      right: false,
                      child: Column(
                        children: [
                          ?banner,
                          Expanded(child: navigationShell),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : CompactNavigationBar(
                  selectedIndex: index,
                  onSelect: navigationShell.goBranch,
                  onCreate: () => _create(context),
                ),
        );
      },
    );
  }
}

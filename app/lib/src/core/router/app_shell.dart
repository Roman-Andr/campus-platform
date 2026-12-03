import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../design_system/foundations/tokens.dart';
import '../l10n/l10n.dart';
import 'campus_shortcuts.dart';
import 'compact_navigation_bar.dart';
import 'destinations.dart';

/// Shared navigation chrome for the section and catalog navigators.
class AppShell extends StatelessWidget {
  const AppShell({
    required this.content,
    required this.destination,
    required this.onSelect,
    this.banner,
    this.catalog = false,
    super.key,
  });

  final Widget content;
  final CampusDestination destination;
  final ValueChanged<int> onSelect;
  final Widget? banner;
  final bool catalog;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const destinations = CampusDestination.values;
    final index = destination.index;
    return LayoutBuilder(
      builder: (context, constraints) {
        final rail = constraints.maxWidth >= CampusGeometry.railBreakpoint;
        final wide = constraints.maxWidth >= CampusGeometry.wideBreakpoint;
        final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
        return CallbackShortcuts(
          bindings: {
            createListingShortcut: () => unawaited(showCreateActions(context)),
          },
          child: Scaffold(
            body: Row(
              children: [
                if (rail)
                  NavigationRail(
                    extended: wide,
                    minExtendedWidth: CampusGeometry.wideRailWidth,
                    scrollable: true,
                    selectedIndex: index,
                    onDestinationSelected: onSelect,
                    labelType:
                        wide || MediaQuery.textScalerOf(context).scale(14) > 20
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    leading: FilledButton(
                      key: const Key('shell-create'),
                      onPressed: () => showCreateActions(context),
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
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth:
                                  CampusGeometry.wideRailWidth -
                                  3 * CampusSpace.lg,
                            ),
                            child: Text(item.label(l10n)),
                          ),
                        ),
                    ],
                  ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth:
                            wide &&
                                (catalog ||
                                    destination == CampusDestination.chats)
                            ? double.infinity
                            : CampusGeometry.readingWidth,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ?banner,
                          Expanded(child: content),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: rail || catalog || keyboardVisible
                ? null
                : CompactNavigationBar(
                    selectedIndex: index,
                    onSelect: onSelect,
                    onCreate: () => showCreateActions(context),
                  ),
          ),
        );
      },
    );
  }
}

import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/domain/feed.dart';
import '../../listings/presentation/listings_screens.dart';

typedef DiscoverySelection = ({Visibility area, FeedFilters filters});

const discoveryAreas = [
  Visibility.city,
  Visibility.faculty,
  Visibility.dormitory,
];
const thingKinds = [FeedKind.giveaway, FeedKind.exchange, FeedKind.loan];

String discoveryAreaLabel(AppLocalizations l, Visibility area) =>
    area == Visibility.city ? l.discoveryCampus : scopeName(l, area);

class DiscoveryFiltersSheet extends StatefulWidget {
  const DiscoveryFiltersSheet({
    required this.selection,
    required this.categories,
    required this.dormitories,
    super.key,
  });

  final DiscoverySelection selection;
  final Map<String, String> categories;
  final Map<String, String> dormitories;

  @override
  State<DiscoveryFiltersSheet> createState() => _DiscoveryFiltersSheetState();
}

class _DiscoveryFiltersSheetState extends State<DiscoveryFiltersSheet> {
  late Visibility area = widget.selection.area;
  late FeedFilters filters = widget.selection.filters;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final kind = filters.kind?.apiValue ?? '';
    final category = filters.categoryId ?? '';
    final dormitory = filters.dormitoryId ?? '';
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: CampusSpace.page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: CampusSpace.md,
              children: [
                SectionHeading(title: l.discoveryFilters),
                _FilterField(
                  key: const Key('feed-filter-area'),
                  label: l.discoveryArea,
                  value: area.toJson(),
                  options: {
                    for (final scope in discoveryAreas)
                      scope.toJson(): discoveryAreaLabel(l, scope),
                  },
                  onChanged: (value) => setState(
                    () => area = discoveryAreas.singleWhere(
                      (scope) => scope.toJson() == value,
                    ),
                  ),
                ),
                _FilterField(
                  key: const Key('feed-filter-kind'),
                  label: l.discoveryKind,
                  value: kind,
                  options: {
                    '': l.feedFilterAllKinds,
                    for (final kind in FeedKind.values)
                      kind.apiValue: listingKindName(l, kind.apiValue),
                  },
                  onChanged: (value) => setState(
                    () => filters = filters.withKind(FeedKind.fromApi(value)),
                  ),
                ),
                _FilterField(
                  key: const Key('feed-filter-category'),
                  label: l.discoveryCategory,
                  value: category,
                  options: {
                    '': l.feedFilterAllCategories,
                    ...widget.categories,
                    if (!widget.categories.containsKey(category) &&
                        category.isNotEmpty)
                      category: l.discoveryUnavailableFilter,
                  },
                  onChanged: (value) => setState(
                    () => filters = filters.withCategory(
                      value.isEmpty ? null : value,
                    ),
                  ),
                ),
                _FilterField(
                  key: const Key('feed-filter-dormitory'),
                  label: l.profileDormitory,
                  value: dormitory,
                  options: {
                    '': l.feedFilterAllDormitories,
                    ...widget.dormitories,
                    if (!widget.dormitories.containsKey(dormitory) &&
                        dormitory.isNotEmpty)
                      dormitory: l.discoveryUnavailableFilter,
                  },
                  onChanged: (value) => setState(
                    () => filters = filters.withDormitory(
                      value.isEmpty ? null : value,
                    ),
                  ),
                ),
              ],
            ),
          ),
          BottomActions(
            children: [
              TextButton(
                onPressed: filters.isEmpty
                    ? null
                    : () => setState(() => filters = FeedFilters.none),
                child: Text(l.feedFiltersReset),
              ),
              FilledButton(
                key: const Key('feed-filters-apply'),
                onPressed: () =>
                    Navigator.pop(context, (area: area, filters: filters)),
                child: Text(l.discoveryApply),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterField extends StatelessWidget {
  const _FilterField({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isExpanded: true,
        itemHeight: null,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
                child: Text(option.value),
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    ),
  );
}

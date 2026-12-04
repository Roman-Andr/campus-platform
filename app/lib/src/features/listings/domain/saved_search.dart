import '../../../core/api/api_client.dart';
import 'feed.dart';

typedef FeedQuery = ({FeedFilters filters, String? query});

/// Feed selection represented by the same filter fields as the discovery API.
ListingFeedFilters savedSearchFilters({
  required Visibility area,
  required bool items,
  required FeedQuery selection,
}) => ListingFeedFilters(
  area: area,
  catalog: items
      ? const ListingFeedFiltersCatalogListingCatalog(ListingCatalog.items)
      : null,
  kind: selection.filters.kind?.apiValue,
  categoryId: selection.filters.categoryId,
  dormitoryId: selection.filters.dormitoryId,
  q: selection.query,
);

FeedQuery savedFeedQuery(ListingFeedFilters filters) => (
  filters: FeedFilters(
    kind: FeedKind.fromApi(filters.kind),
    categoryId: filters.categoryId,
    dormitoryId: filters.dormitoryId,
  ),
  query: filters.q,
);

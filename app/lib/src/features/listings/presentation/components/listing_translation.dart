import '../../../../core/api/api_client.dart';

String? listingTranslationId(ListingOutput? listing) {
  if (listing == null ||
      listing.status == ListingStatus.hidden ||
      listing.status == ListingStatus.draft) {
    return null;
  }
  return listing.id;
}

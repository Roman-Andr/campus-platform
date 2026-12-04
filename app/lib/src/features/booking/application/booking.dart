import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/database/offline_snapshot.dart';
import '../domain/booking_grid.dart';

final bookingResourcesProvider = FutureProvider.autoDispose<ResourceCatalog>(
  (ref) => ref.watch(campusApiProvider).booking.listBookingResources(),
);

final myResourceBookingsProvider = FutureProvider.autoDispose<MyBookings>((
  ref,
) {
  final api = ref.watch(campusApiProvider).booking;
  return offlineSnapshot(
    ref,
    'resource-bookings',
    fetch: api.myResourceBookings,
    decode: MyBookings.fromJson,
    encode: (bookings) => bookings.toJson(),
  );
});

typedef GridQuery = ({String resourceId, String? day, DateTime? at});

final resourceSlotsProvider = FutureProvider.autoDispose
    .family<SlotGrid, GridQuery>((ref, query) async {
      final api = ref.watch(campusApiProvider).booking;
      var day = query.day;
      final at = query.at;
      if (day == null && at != null) {
        final resource = await api.getBookingResource(
          resourceId: query.resourceId,
        );
        day = bookingDayAt(at, resource.timezone);
      }
      return api.getResourceSlots(resourceId: query.resourceId, day: day);
    });

/// Null means the server has refused this account access to management.
final managedResourcesProvider = FutureProvider.autoDispose<ManagedResources?>((
  ref,
) async {
  try {
    return await ref
        .watch(campusApiProvider)
        .booking
        .listManagedBookingResources();
  } on Object catch (error) {
    if (ApiFailure.from(error) case ProblemFailure(status: 403)) return null;
    rethrow;
  }
});

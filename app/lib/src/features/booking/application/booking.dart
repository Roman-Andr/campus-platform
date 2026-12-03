import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../domain/booking_grid.dart';

final bookingResourcesProvider = FutureProvider.autoDispose<ResourceCatalog>(
  (ref) => ref.watch(campusApiProvider).booking.listBookingResources(),
);

final myResourceBookingsProvider = FutureProvider.autoDispose<MyBookings>(
  (ref) => ref.watch(campusApiProvider).booking.myResourceBookings(),
);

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

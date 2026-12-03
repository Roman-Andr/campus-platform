import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/generated/campus_api.dart';
import '../../../core/time/city_time.dart';

/// Calendar date of an instant in the resource's campus, as expected by the API.
String bookingDayAt(DateTime instant, String timezone) =>
    _dateKey(tz.TZDateTime.from(instant, cityLocation(timezone)));

String shiftBookingDay(String day, int days) =>
    _dateKey(DateTime.parse('${day}T00:00:00Z').add(Duration(days: days)));

String _dateKey(DateTime date) => date.toIso8601String().split('T').first;

/// Longest bookable run from [index], stopping at a gap or an unavailable slot.
int consecutiveAvailableSlots(List<ResourceSlot> slots, int index, int limit) {
  var count = 0;
  for (final slot in slots.skip(index).take(limit)) {
    if (!slot.available ||
        (count > 0 && slots[index + count - 1].endsAt != slot.startsAt)) {
      break;
    }
    count++;
  }
  return count;
}

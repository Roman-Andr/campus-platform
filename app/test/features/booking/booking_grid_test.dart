import 'package:campus/src/core/api/generated/campus_api.dart';
import 'package:campus/src/features/booking/domain/booking_grid.dart';
import 'package:flutter_test/flutter_test.dart';

ResourceSlot slot(int minute, {bool available = true}) => ResourceSlot(
  startsAt: DateTime.utc(2026, 12, 18, 7, minute),
  endsAt: DateTime.utc(2026, 12, 18, 7, minute + 30),
  available: available,
  bookedByMe: false,
  canJoinWaitlist: !available,
  queue: const ResourceSlotQueueNull(null),
);

void main() {
  test('local date navigation uses the resource campus and calendar days', () {
    final date = bookingDayAt(DateTime.utc(2026, 12, 31, 22), 'Europe/Minsk');
    expect(date, '2027-01-01');
    expect(shiftBookingDay(date, -1), '2026-12-31');
  });

  test('consecutive selection stops at a gap, occupied slot, or limit', () {
    final slots = [slot(0), slot(30), slot(60, available: false), slot(120)];
    expect(consecutiveAvailableSlots(slots, 0, 3), 2);
    expect(consecutiveAvailableSlots(slots, 0, 1), 1);
    expect(consecutiveAvailableSlots(slots, 2, 3), 0);
    expect(consecutiveAvailableSlots([slot(0), slot(60)], 0, 3), 1);
  });
}

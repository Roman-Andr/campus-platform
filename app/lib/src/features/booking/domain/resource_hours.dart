/// Parses a wall time used in an opening window. Midnight at the end of a
/// day is written as 24:00 so a window never spans two weekdays.
int? parseResourceTime(String text) {
  final parts = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
  if (parts == null) return null;
  final hour = int.parse(parts[1]!);
  final minute = int.parse(parts[2]!);
  if (hour > 24 || minute > 59 || (hour == 24 && minute != 0)) return null;
  return hour * 60 + minute;
}

String formatResourceTime(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:'
    '${(minute % 60).toString().padLeft(2, '0')}';

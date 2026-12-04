import 'package:clock/clock.dart';

bool validFoodLifetime(String text, int maxMinutes) {
  final value = text.trim();
  if (value.isEmpty) return true;
  final minutes = int.tryParse(value, radix: 10);
  return minutes != null && minutes > 0 && minutes <= maxMinutes;
}

DateTime? foodDeadline(String text, int maxMinutes) {
  final minutes = int.tryParse(text.trim(), radix: 10);
  if (minutes == null || minutes == maxMinutes) return null;
  return clock.now().toUtc().add(Duration(minutes: minutes));
}

import 'package:clock/clock.dart';

bool validFoodLifetime(String text, int maxMinutes, {DateTime? original}) {
  final value = text.trim();
  if (value.isEmpty) {
    if (original == null) return true;
    final remaining = original.difference(clock.now());
    return remaining > Duration.zero &&
        remaining <= Duration(minutes: maxMinutes);
  }
  final minutes = int.tryParse(value, radix: 10);
  return minutes != null && minutes > 0 && minutes <= maxMinutes;
}

DateTime? foodDeadline(String text, int maxMinutes, {DateTime? original}) {
  if (text.trim().isEmpty) return original;
  final minutes = int.tryParse(text.trim(), radix: 10);
  if (minutes == null || minutes == maxMinutes) return null;
  return clock.now().toUtc().add(Duration(minutes: minutes));
}

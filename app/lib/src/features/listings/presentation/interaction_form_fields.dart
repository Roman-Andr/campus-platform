import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/time/city_time.dart';
import '../../../core/widgets/city_date_time_picker.dart';

/// The same campus calendar and date range are used for meetings and lessons.
class AgreementTimeField extends StatelessWidget {
  const AgreementTimeField({
    required this.value,
    required this.timezone,
    required this.city,
    required this.onChanged,
    this.enabled = true,
    this.now,
    super.key,
  });

  final DateTime value;
  final String timezone;
  final String city;
  final ValueChanged<DateTime> onChanged;
  final bool enabled;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final now = tz.TZDateTime.from(
      this.now ?? clock.now(),
      cityLocation(timezone),
    );
    final today = DateTime(now.year, now.month, now.day);
    return CityDateTimePicker(
      value: value,
      timezone: timezone,
      city: city,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      onChanged: onChanged,
      alwaysShowZone: true,
      enabled: enabled,
    );
  }
}

class InteractionReasonField extends StatelessWidget {
  const InteractionReasonField({
    required this.fieldKey,
    this.controller,
    this.onChanged,
    required this.label,
    required this.maxLength,
    this.hint,
    this.validator,
    this.enabled = true,
    super.key,
  });

  final Key fieldKey;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final String label;
  final int maxLength;
  final String? hint;
  final FormFieldValidator<String>? validator;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextFormField(
    key: fieldKey,
    controller: controller,
    onChanged: onChanged,
    enabled: enabled,
    minLines: 2,
    maxLines: 4,
    maxLength: maxLength,
    textInputAction: TextInputAction.newline,
    decoration: InputDecoration(labelText: label, helperText: hint),
    validator: validator,
  );
}

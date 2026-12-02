import 'package:material_ui/material_ui.dart';

import '../foundations/tokens.dart';

class CampusFilterField extends StatelessWidget {
  const CampusFilterField({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isExpanded: true,
        itemHeight: null,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
                child: Text(option.value),
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    ),
  );
}

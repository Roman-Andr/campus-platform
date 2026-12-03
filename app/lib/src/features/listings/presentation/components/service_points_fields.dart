import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../points/domain/points.dart';

class ServicePointsFields extends StatelessWidget {
  const ServicePointsFields({
    required this.paid,
    required this.duration,
    required this.onChanged,
    super.key,
  });

  final bool paid;
  final TextEditingController duration;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FormSection(
      title: l.pointsTitle,
      child: Column(
        children: [
          DropdownButtonFormField<bool>(
            key: const Key('service-points-mode'),
            initialValue: paid,
            decoration: InputDecoration(labelText: l.pointsMode),
            items: [
              DropdownMenuItem(value: false, child: Text(l.pointsModeFree)),
              DropdownMenuItem(value: true, child: Text(l.pointsModePaid)),
            ],
            onChanged: (value) {
              if (value != null) onChanged(value);
            },
          ),
          if (paid)
            TextFormField(
              key: const Key('service-points-duration'),
              controller: duration,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: l.pointsDuration,
                helperText: l.pointsDurationHint,
              ),
              validator: (value) => parsePointsDuration(value ?? '') == null
                  ? l.pointsDurationInvalid
                  : null,
            ),
        ],
      ),
    );
  }
}

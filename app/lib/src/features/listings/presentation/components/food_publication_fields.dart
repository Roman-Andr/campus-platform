import 'package:material_ui/material_ui.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/l10n/l10n.dart';
import '../../domain/food.dart';
import 'food_time_left.dart';

class FoodPublicationFields extends StatelessWidget {
  const FoodPublicationFields({
    required this.lifetime,
    this.original,
    required this.maxMinutes,
    required this.publishing,
    this.enabled = true,
    super.key,
  });

  final TextEditingController lifetime;
  final DateTime? original;
  final int maxMinutes;
  final bool Function() publishing;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.sm,
      children: [
        if (original case final deadline? when lifetime.text.trim().isEmpty)
          FoodTimeLeft(deadline),
        TextFormField(
          key: const Key('food-lifetime'),
          controller: lifetime,
          enabled: enabled,
          decoration: InputDecoration(
            labelText: original == null
                ? l.foodLifetime
                : l.foodReplacementLifetime,
            hintText: original == null ? '$maxMinutes' : null,
            helperText: original == null
                ? l.foodLifetimeLimit(maxMinutes)
                : null,
            helperMaxLines: 2,
          ),
          keyboardType: TextInputType.number,
          validator: (value) =>
              !publishing() ||
                  validFoodLifetime(value ?? '', maxMinutes, original: original)
              ? null
              : l.foodLifetimeInvalid(maxMinutes),
        ),
        FormField<bool>(
          initialValue: false,
          validator: (value) =>
              publishing() && value != true ? l.foodWarningRequired : null,
          builder: (field) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CheckboxListTile(
                key: const Key('food-warning'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: field.value,
                onChanged: enabled ? field.didChange : null,
                title: Text(l.foodWarning),
              ),
              if (field.errorText case final error?)
                Text(
                  error,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<FoodPublicationInput?> confirmFoodPublication(
  BuildContext context, {
  required int maxMinutes,
  required String label,
}) => showDialog<FoodPublicationInput>(
  context: context,
  builder: (_) => _FoodPublicationDialog(maxMinutes: maxMinutes, label: label),
);

class _FoodPublicationDialog extends StatefulWidget {
  const _FoodPublicationDialog({required this.maxMinutes, required this.label});

  final int maxMinutes;
  final String label;

  @override
  State<_FoodPublicationDialog> createState() => _FoodPublicationDialogState();
}

class _FoodPublicationDialogState extends State<_FoodPublicationDialog> {
  final _form = GlobalKey<FormState>();
  final _lifetime = TextEditingController();

  @override
  void dispose() {
    _lifetime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.label),
    content: Form(
      key: _form,
      child: FoodPublicationFields(
        lifetime: _lifetime,
        maxMinutes: widget.maxMinutes,
        publishing: () => true,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.consentCancel),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.of(context).pop(
            FoodPublicationInput(
              foodExpiresAt: foodDeadline(_lifetime.text, widget.maxMinutes),
            ),
          );
        },
        child: Text(widget.label),
      ),
    ],
  );
}

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';
import '../../domain/loan.dart';

/// The return period a new loan starts with, in days.
const defaultLoanPeriodDays = 7;

String itemKindLabel(AppLocalizations l, String kind) => switch (kind) {
  'giveaway' => l.itemEditorGiveaway,
  'exchange' => l.itemEditorExchange,
  loanKind => l.itemEditorLoan,
  _ => l.listingTitle,
};

String itemScopeLabel(AppLocalizations l, Visibility scope) => switch (scope) {
  VisibilityKnown(value: VisibilityValue.city) => l.listingsCity,
  VisibilityKnown(value: VisibilityValue.faculty) => l.profileFaculty,
  VisibilityKnown(value: VisibilityValue.dormitory) => l.profileDormitory,
  _ => l.itemEditorUnavailableScope,
};

String itemAudienceLabel(AppLocalizations l, Audience audience) =>
    audience == Audience.community ? l.listingCommunity : l.listingStudents;

class ItemFormatSection extends StatelessWidget {
  const ItemFormatSection({
    required this.kind,
    required this.onChanged,
    super.key,
  });
  final String kind;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final change = onChanged;
    return FormSection(
      title: l.itemEditorFormat,
      child: change == null
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: ScopeBadge(label: itemKindLabel(l, kind)),
            )
          : Wrap(
              spacing: CampusSpace.sm,
              runSpacing: CampusSpace.xs,
              children: [
                for (final option in ['giveaway', 'exchange', loanKind])
                  ChoiceChip(
                    label: Text(itemKindLabel(l, option)),
                    selected: option == kind,
                    onSelected: (selected) {
                      if (selected) change(option);
                    },
                  ),
              ],
            ),
    );
  }
}

class LoanPeriodSection extends StatelessWidget {
  const LoanPeriodSection({
    required this.controller,
    required this.initial,
    required this.enabled,
    required this.maxDays,
    super.key,
  });
  final TextEditingController controller;
  final ListingOutput? initial;
  final bool enabled;
  final int maxDays;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final item = initial;
    return FormSection(
      title: l.itemEditorLoanTerms,
      child: item == null
          ? TextFormField(
              key: const Key('loan-days'),
              controller: controller,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: l.loanPeriodLabel,
                helperText: l.loanPeriodHint(maxDays),
                helperMaxLines: 3,
              ),
              validator: (value) {
                final days = int.tryParse(value?.trim() ?? '');
                return days == null || days < 1 || days > maxDays
                    ? l.loanPeriodInvalid(maxDays)
                    : null;
              },
            )
          : Text(
              l.loanPeriodFixed(item.loanDays ?? 0),
              key: const Key('loan-days-fixed'),
            ),
    );
  }
}

class ListingScopeFields extends StatelessWidget {
  const ListingScopeFields({
    required this.scopes,
    required this.scope,
    required this.audience,
    required this.onScopeChanged,
    required this.onAudienceChanged,
    this.notice,
    super.key,
  });
  final List<Visibility> scopes;
  final Visibility scope;
  final Audience audience;
  final ValueChanged<Visibility?>? onScopeChanged;
  final ValueChanged<Audience?>? onAudienceChanged;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scopeAvailable = scopes.contains(scope);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<Visibility>(
          key: ValueKey(scope),
          isExpanded: true,
          initialValue: scope,
          decoration: InputDecoration(labelText: l.itemEditorArea),
          items: [
            for (final option in {...scopes, if (!scopeAvailable) scope})
              DropdownMenuItem(
                value: option,
                enabled: scopes.contains(option),
                child: Text(itemScopeLabel(l, option)),
              ),
          ],
          validator: (value) => onScopeChanged != null && !scopeAvailable
              ? l.itemEditorUnavailableScope
              : null,
          onChanged: onScopeChanged,
        ),
        const SizedBox(height: CampusSpace.md),
        DropdownButtonFormField<Audience>(
          key: ValueKey(audience),
          isExpanded: true,
          initialValue: audience,
          decoration: InputDecoration(labelText: l.listingAudience),
          items: [
            for (final option in {
              Audience.students,
              Audience.community,
              audience,
            })
              DropdownMenuItem(
                value: option,
                child: Text(itemAudienceLabel(l, option)),
              ),
          ],
          onChanged: onAudienceChanged,
        ),
        if (notice case final message?) ...[
          const SizedBox(height: CampusSpace.sm),
          Text(message),
        ],
      ],
    );
  }
}

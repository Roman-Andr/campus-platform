import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../../core/api/api_client.dart';
import '../../../../core/api/api_failure_message.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../affiliations/domain/affiliation.dart';
import 'listing_editor_sections.dart';

List<Visibility> listingEditorScopes(UserOutput? user) => [
  Visibility.city,
  if (user?.confirmedAreaId(AreaKind.faculty) != null) Visibility.faculty,
  if (user?.confirmedAreaId(AreaKind.dormitory) != null) Visibility.dormitory,
];

String listingEditorAudience(AppLocalizations l, Audience audience) =>
    audience == Audience.community ? l.listingCommunity : l.listingStudents;

Widget listingEditorCategory(
  AppLocalizations l, {
  required String editor,
  required AsyncValue<List<CategoryOutput>> categories,
  required String? selected,
  required ValueChanged<String?> onChanged,
  required VoidCallback onRetry,
  String? error,
  bool optional = false,
}) => categories.when(
  loading: () => LinearProgressIndicator(semanticsLabel: l.listingCategory),
  error: (error, _) => InlineNotice(
    message: apiFailureMessage(l, error),
    tone: NoticeTone.error,
    action: TextButton(onPressed: onRetry, child: Text(l.errorRetry)),
  ),
  data: (items) => ListingCategoryField(
    key: Key('$editor-category'),
    items: items,
    value: selected,
    onChanged: onChanged,
    error: error,
    optional: optional,
  ),
);

List<Widget> collectiveListingTextFields(
  AppLocalizations l, {
  required String editor,
  required TextEditingController title,
  required TextEditingController description,
}) {
  String? requiredText(String? value) =>
      value == null || value.trim().isEmpty ? l.listingEditorRequired : null;
  return [
    TextFormField(
      key: Key('$editor-title'),
      controller: title,
      decoration: InputDecoration(labelText: l.listingTitle),
      validator: requiredText,
    ),
    TextFormField(
      key: Key('$editor-description'),
      controller: description,
      minLines: 3,
      maxLines: null,
      decoration: InputDecoration(labelText: l.listingDescription),
      validator: requiredText,
    ),
  ];
}

Widget collectiveListingCategory(
  AppLocalizations l, {
  required String editor,
  required AsyncValue<List<CategoryOutput>> categories,
  required String? selected,
  required ValueChanged<String?> onChanged,
  required VoidCallback onRetry,
}) => categories.when(
  loading: () => const LinearProgressIndicator(),
  error: (error, _) => Column(
    children: [
      Text(apiFailureMessage(l, error)),
      TextButton(onPressed: onRetry, child: Text(l.errorRetry)),
    ],
  ),
  data: (items) => items.isEmpty
      ? Text(l.listingCategoriesEmpty)
      : DropdownButtonFormField<String>(
          key: Key('$editor-category'),
          isExpanded: true,
          initialValue: items.any((item) => item.id == selected)
              ? selected
              : null,
          decoration: InputDecoration(labelText: l.listingCategory),
          items: [
            for (final item in items)
              DropdownMenuItem(value: item.id, child: Text(item.name)),
          ],
          validator: (value) =>
              items.any((item) => item.id == value) ? null : l.profileChoose,
          onChanged: onChanged,
        ),
);

Map<String, String> listingEditorFieldErrors(AppLocalizations l, Object error) {
  if (ApiFailure.from(error) case ProblemFailure(
    :final code,
    :final fieldErrors,
    :final problem,
  )) {
    return {
      for (final field in fieldErrors)
        ?field.pointer?.split('/').elementAtOrNull(1):
            l.listingEditorCheckField,
      if (code == ProblemCode.listingCategoryInvalid)
        'category_id': l.listingEditorCategoryInvalid,
      if (code == ProblemCode.helpDeadlineInvalid)
        'actual_until': l.helpDeadlineInvalid,
      if (code == ProblemCode.listingSkillTagsInvalid)
        'tags': problem.detail ?? l.listingEditorCheckField,
      if (code == ProblemCode.listingHelpLocationInvalid)
        'help_location': problem.detail ?? l.listingEditorCheckField,
    };
  }
  return {};
}

bool validateListingEditor(GlobalKey<FormState> form) {
  final invalid = form.currentState!.validateGranularly();
  if (invalid.isEmpty) return true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final field = invalid.first;
    if (field.mounted) Scrollable.ensureVisible(field.context, alignment: 0.1);
  });
  return false;
}

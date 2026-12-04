import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../../core/api/api_client.dart';
import '../../../../core/design_system/components/components.dart';
import '../../../../core/design_system/foundations/tokens.dart';
import '../../../../core/design_system/patterns/patterns.dart';
import '../../../../core/l10n/l10n.dart';
import '../listings_screens.dart' show scopeName;

class ListingEditorFrame extends StatelessWidget {
  const ListingEditorFrame({
    required this.form,
    required this.title,
    required this.sections,
    required this.actions,
    required this.busy,
    this.onDraftChanged,
    super.key,
  });

  final GlobalKey<FormState> form;
  final String title;
  final List<Widget> sections;
  final Widget actions;
  final bool busy;
  final VoidCallback? onDraftChanged;

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    onChanged: onDraftChanged,
    child: FlowScaffold(
      title: title,
      footer: [actions],
      children: [
        for (final section in sections)
          ExcludeFocus(
            excluding: busy,
            child: AbsorbPointer(absorbing: busy, child: section),
          ),
      ],
    ),
  );
}

class ListingDetailsSection extends StatelessWidget {
  const ListingDetailsSection({
    required this.editor,
    required this.title,
    required this.description,
    required this.titleLabel,
    required this.descriptionLabel,
    required this.category,
    required this.fieldErrors,
    required this.onEdit,
    super.key,
  });

  final String editor;
  final TextEditingController title;
  final TextEditingController description;
  final String titleLabel;
  final String descriptionLabel;
  final Widget category;
  final Map<String, String> fieldErrors;
  final ValueChanged<String> onEdit;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String? requiredText(String? value) =>
        value == null || value.trim().isEmpty ? l.signInNameRequired : null;
    return FormSection(
      title: l.listingEditorDetails,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: CampusSpace.md,
        children: [
          TextFormField(
            key: Key('$editor-title'),
            controller: title,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: titleLabel,
              errorText: fieldErrors['title'],
            ),
            validator: requiredText,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            onChanged: (_) => onEdit('title'),
          ),
          TextFormField(
            key: Key('$editor-description'),
            controller: description,
            minLines: 3,
            maxLines: null,
            decoration: InputDecoration(
              labelText: descriptionLabel,
              errorText: fieldErrors['description'],
            ),
            validator: requiredText,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            onChanged: (_) => onEdit('description'),
          ),
          category,
        ],
      ),
    );
  }
}

class ListingCategoryField extends StatelessWidget {
  const ListingCategoryField({
    required this.items,
    required this.value,
    required this.onChanged,
    this.error,
    this.optional = false,
    super.key,
  });

  final bool optional;
  final List<CategoryOutput> items;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (items.isEmpty) return InlineNotice(message: l.listingCategoriesEmpty);
    return DropdownButtonFormField<String>(
      initialValue: items.any((item) => item.id == value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: l.listingCategory,
        errorText: error,
      ),
      items: [
        for (final item in items)
          DropdownMenuItem(value: item.id, child: Text(item.name)),
      ],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (value) =>
          (optional && value == null) || items.any((item) => item.id == value)
          ? null
          : l.profileChoose,
      onChanged: onChanged,
    );
  }
}

class ListingVisibilitySection extends StatelessWidget {
  const ListingVisibilitySection({
    required this.editor,
    required this.scope,
    required this.scopes,
    required this.audience,
    required this.onScopeChanged,
    required this.onAudienceChanged,
    required this.fieldErrors,
    super.key,
  });

  final String editor;
  final Visibility scope;
  final List<Visibility> scopes;
  final Audience audience;
  final ValueChanged<Visibility?> onScopeChanged;
  final ValueChanged<Audience?>? onAudienceChanged;
  final Map<String, String> fieldErrors;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FormSection(
      title: l.listingEditorVisibility,
      child: Column(
        spacing: CampusSpace.md,
        children: [
          DropdownButtonFormField<Visibility>(
            key: Key('$editor-scope'),
            initialValue: scope,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: l.listingScope,
              errorText: fieldErrors['visibility'],
            ),
            items: [
              for (final value in scopes)
                DropdownMenuItem(
                  value: value,
                  child: Text(scopeName(l, value)),
                ),
            ],
            onChanged: onScopeChanged,
          ),
          DropdownButtonFormField<Audience>(
            key: Key('$editor-audience'),
            initialValue: audience,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: l.listingAudience,
              errorText: fieldErrors['audience'],
            ),
            items: [
              DropdownMenuItem(
                value: Audience.students,
                child: Text(l.listingStudents),
              ),
              DropdownMenuItem(
                value: Audience.community,
                child: Text(l.listingCommunity),
              ),
            ],
            onChanged: onAudienceChanged,
          ),
        ],
      ),
    );
  }
}

class ListingEditorActions extends StatelessWidget {
  const ListingEditorActions({
    required this.publishKey,
    required this.publishLabel,
    required this.busy,
    required this.onPublish,
    required this.onPreview,
    this.error,
    this.onSaveLocal,
    super.key,
  });

  final Key publishKey;
  final String publishLabel;
  final bool busy;
  final VoidCallback? onPublish;
  final VoidCallback? onPreview;
  final VoidCallback? onSaveLocal;
  final Widget? error;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: CampusSpace.sm,
    children: [
      ?error,
      BusyAction(
        key: publishKey,
        label: publishLabel,
        busy: busy,
        onPressed: onPublish,
      ),
      if (onSaveLocal case final save?)
        OutlinedButton(
          key: const Key('service-save-draft'),
          onPressed: busy ? null : save,
          child: Text(context.l10n.itemDraftSaveLocal),
        ),
      OutlinedButton(
        onPressed: onPreview,
        child: Text(
          context.l10n.listingEditorPreview,
          textAlign: TextAlign.center,
        ),
      ),
    ],
  );
}

Future<void> showListingPreview(
  BuildContext context, {
  required String title,
  required String description,
  required List<(String, String)> details,
}) async {
  final l = context.l10n;
  await showCampusDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(l.listingEditorPreview),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: CampusSpace.md,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          Text(description),
          for (final (label, value) in details)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelLarge),
                Text(value),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.consentClose),
        ),
      ],
    ),
  );
}

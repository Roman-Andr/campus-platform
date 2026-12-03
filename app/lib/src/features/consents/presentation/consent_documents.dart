import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/api_error_view.dart';
import '../application/consents.dart';

String documentTitle(AppLocalizations l10n, DocumentKind kind) =>
    switch (kind) {
      DocumentKindKnown(value: DocumentKindValue.communityRules) =>
        l10n.consentRules,
      DocumentKindKnown(value: DocumentKindValue.privacyPolicy) =>
        l10n.consentPrivacy,
      DocumentKindKnown(value: DocumentKindValue.personalDataProcessing) =>
        l10n.consentProcessing,
      DocumentKindKnown(value: DocumentKindValue.crossBorderTransfer) =>
        l10n.consentCrossBorder,
      DocumentKindKnown(value: DocumentKindValue.aiProviderTransfer) =>
        l10n.assistantProviderConsent,
      _ => l10n.consentDocuments,
    };

/// Links open the complete server text in the interface language.
class ConsentDocuments extends ConsumerWidget {
  const ConsentDocuments({this.collapsible = false, super.key});

  final bool collapsible;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(documentsProvider)
      .when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => ApiErrorView(
          error: error,
          onRetry: () => ref.invalidate(documentsProvider),
        ),
        data: (documents) {
          if (documents.isEmpty) {
            final l10n = context.l10n;
            return StatePanel(
              title: l10n.consentDocumentsEmpty,
              description: l10n.consentDocumentsEmptyHint,
              icon: Icons.description_outlined,
              action: TextButton(
                onPressed: () => ref.invalidate(documentsProvider),
                child: Text(l10n.errorRetry),
              ),
            );
          }
          final list = ConsentDocumentList(documents: documents);
          if (!collapsible) return list;
          return ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(context.l10n.consentCurrentDocuments),
            children: [list],
          );
        },
      );
}

class ConsentDocumentList extends StatelessWidget {
  const ConsentDocumentList({required this.documents, super.key});

  final List<DocumentOutput> documents;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final document in documents)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(documentTitle(context.l10n, document.kind)),
          subtitle: Text(context.l10n.consentDocumentVersion(document.version)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showCampusDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(documentTitle(context.l10n, document.kind)),
              scrollable: true,
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.consentDocumentVersion(document.version)),
                  const SizedBox(height: CampusSpace.md),
                  SelectableText(document.text),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.l10n.consentClose),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class ConsentCheckboxes extends StatelessWidget {
  const ConsentCheckboxes({
    required this.requiredAccepted,
    required this.crossBorderAccepted,
    required this.showCrossBorder,
    required this.onRequiredChanged,
    required this.onCrossBorderChanged,
    super.key,
  });

  final bool requiredAccepted;
  final bool crossBorderAccepted;
  final bool showCrossBorder;
  final ValueChanged<bool>? onRequiredChanged;
  final ValueChanged<bool>? onCrossBorderChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      CheckboxListTile(
        key: const Key('consent-required'),
        contentPadding: EdgeInsets.zero,
        value: requiredAccepted,
        onChanged: onRequiredChanged == null
            ? null
            : (value) => onRequiredChanged!(value!),
        title: Text(context.l10n.consentAcceptRequired),
      ),
      if (showCrossBorder)
        CheckboxListTile(
          key: const Key('consent-cross-border'),
          contentPadding: EdgeInsets.zero,
          value: crossBorderAccepted,
          onChanged: onCrossBorderChanged == null
              ? null
              : (value) => onCrossBorderChanged!(value!),
          title: Text(context.l10n.consentCrossBorderOptional),
          subtitle: Text(context.l10n.consentCrossBorderEffects),
        ),
    ],
  );
}

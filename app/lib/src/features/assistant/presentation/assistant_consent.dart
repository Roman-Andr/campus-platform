import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../consents/application/consents.dart';
import '../../consents/presentation/consent_documents.dart';
import '../../translation/application/translation.dart';

class AssistantConsent extends ConsumerStatefulWidget {
  const AssistantConsent({required this.onAccepted, super.key});

  final VoidCallback onAccepted;

  @override
  ConsumerState<AssistantConsent> createState() => _AssistantConsentState();
}

class _AssistantConsentState extends ConsumerState<AssistantConsent> {
  bool _busy = false;
  bool _accepted = false;
  bool _crossBorderAccepted = false;
  Object? _error;

  Future<void> _accept(DocumentOutput ai, DocumentOutput? crossBorder) async {
    final api = ref.read(campusApiProvider).consents;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (crossBorder != null) {
        await api.changeCrossBorderConsent(
          body: CrossBorderInput(documentId: crossBorder.id, accepted: true),
        );
        if (!mounted) return;
        ref.invalidate(consentStatusProvider);
      }
      await api.changeAiProviderConsent(
        body: AiProviderConsentInput(documentId: ai.id, accepted: true),
      );
      if (!mounted) return;
      ref.invalidate(consentHistoryProvider);
      ref.invalidate(translationAvailableProvider);
      widget.onAccepted();
    } on Object catch (error) {
      if (!mounted) return;
      ref.invalidate(documentsProvider);
      ref.invalidate(consentStatusProvider);
      setState(() {
        _error = error;
        _accepted = false;
        _crossBorderAccepted = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final documents = ref.watch(documentsProvider);
    final transfer = ref.watch(consentStatusProvider);
    final items = documents.asData?.value ?? const <DocumentOutput>[];
    final ai = items
        .where((doc) => doc.kind == DocumentKind.aiProviderTransfer)
        .firstOrNull;
    final crossBorder = transfer.asData?.value == false
        ? crossBorderDocument(items)
        : null;
    final error = _error ?? documents.error ?? transfer.error;
    final unavailable =
        documents.hasValue && ai == null ||
        transfer.asData?.value == false &&
            documents.hasValue &&
            crossBorder == null;

    return ListView(
      padding: CampusSpace.page,
      children: [
        Text(l10n.assistantConsentRequired),
        if (error != null || unavailable)
          InlineNotice(
            message: error == null
                ? l10n.assistantUnavailable
                : apiFailureMessage(l10n, error),
            tone: NoticeTone.error,
            action: TextButton(
              onPressed: () {
                setState(() => _error = null);
                ref.invalidate(documentsProvider);
                ref.invalidate(consentStatusProvider);
              },
              child: Text(l10n.errorRetry),
            ),
          ),
        if (documents.isLoading || transfer.isLoading || _busy)
          const LinearProgressIndicator(),
        if (ai != null && transfer.asData != null && !unavailable) ...[
          ConsentDocumentList(documents: [ai, ?crossBorder]),
          CheckboxListTile(
            value: _accepted,
            title: Text(l10n.assistantConsentConfirm),
            onChanged: _busy
                ? null
                : (accepted) => setState(() => _accepted = accepted ?? false),
          ),
          if (crossBorder != null)
            CheckboxListTile(
              value: _crossBorderAccepted,
              title: Text(l10n.assistantCrossBorderConfirm),
              onChanged: _busy
                  ? null
                  : (accepted) => setState(
                      () => _crossBorderAccepted = accepted ?? false,
                    ),
            ),
          FilledButton(
            onPressed:
                !_busy &&
                    _accepted &&
                    (crossBorder == null || _crossBorderAccepted)
                ? () => _accept(ai, crossBorder)
                : null,
            child: Text(l10n.consentContinue),
          ),
        ],
      ],
    );
  }
}

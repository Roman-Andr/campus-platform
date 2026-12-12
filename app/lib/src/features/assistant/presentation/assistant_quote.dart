import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

class AssistantQuoteDraft {
  const AssistantQuoteDraft({
    required this.conversationId,
    required this.locator,
    required this.text,
  });

  final String conversationId;
  final QuoteLocator locator;
  final String text;
}

// EditableText reports UTF-16 offsets; the server accepts Unicode scalar
// boundaries. A broken surrogate boundary cannot identify a visible span.
({int start, int end, String text})? assistantQuoteSelection(
  String fragment,
  TextSelection selection,
) {
  final start = selection.start;
  final end = selection.end;
  if (start < 0 || start >= end || end > fragment.length) return null;
  bool scalarBoundary(int offset) {
    if (offset == 0 || offset == fragment.length) return true;
    final unit = fragment.codeUnitAt(offset);
    return unit < 0xdc00 || unit > 0xdfff;
  }

  if (!scalarBoundary(start) || !scalarBoundary(end)) return null;
  final selected = fragment.substring(start, end);
  final length = selected.runes.length;
  if (length > 400 || selected.trim().isEmpty) return null;
  final scalarStart = fragment.substring(0, start).runes.length;
  return (start: scalarStart, end: scalarStart + length, text: selected);
}

class AssistantQuoteDialog extends StatefulWidget {
  const AssistantQuoteDialog({
    required this.conversationId,
    required this.turnId,
    required this.fragments,
    super.key,
  });

  final String conversationId;
  final String turnId;
  final List<AssistantQuoteFragment> fragments;

  @override
  State<AssistantQuoteDialog> createState() => _AssistantQuoteDialogState();
}

class _AssistantQuoteDialogState extends State<AssistantQuoteDialog> {
  AssistantQuoteDraft? _draft;
  int? _selectedOrdinal;

  void _select(AssistantQuoteFragment fragment, TextSelection selection) {
    final picked = assistantQuoteSelection(fragment.text, selection);
    // Losing focus on another fragment must not erase the new selection.
    if (picked == null && _selectedOrdinal != fragment.ordinal) return;
    setState(() {
      _selectedOrdinal = picked == null ? null : fragment.ordinal;
      _draft = picked == null
          ? null
          : AssistantQuoteDraft(
              conversationId: widget.conversationId,
              locator: QuoteLocator(
                version: QuoteLocatorVersion.v1,
                turnId: widget.turnId,
                ordinal: fragment.ordinal,
                start: picked.start,
                end: picked.end,
                digest: fragment.digest,
              ),
              text: picked.text,
            );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final draft = _draft;
    return AlertDialog(
      title: Text(l.assistantQuotePick),
      content: SizedBox(
        width: CampusGeometry.readingWidth,
        height: MediaQuery.sizeOf(context).height * .48,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.sm,
          children: [
            Text(l.assistantQuoteHelp),
            Expanded(
              child: ListView(
                children: [
                  for (final fragment in widget.fragments)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: CampusSpace.xs,
                      ),
                      child: SelectableText(
                        fragment.text,
                        key: ValueKey(('quote-fragment', fragment.ordinal)),
                        contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                        onSelectionChanged: (selection, _) =>
                            _select(fragment, selection),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.consentCancel),
        ),
        FilledButton(
          onPressed: draft == null
              ? null
              : () => Navigator.of(context).pop(draft),
          child: Text(l.assistantQuoteAttach),
        ),
      ],
    );
  }
}

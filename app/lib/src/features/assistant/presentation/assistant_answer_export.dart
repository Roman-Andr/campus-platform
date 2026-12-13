import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/l10n/l10n.dart';
import '../application/assistant_export.dart';

enum AssistantExportFormat {
  pdf('pdf', MimeType.pdf),
  markdown('md', MimeType.markdown),
  csv('csv', MimeType.csv);

  const AssistantExportFormat(this.extension, this.mimeType);

  final String extension;
  final MimeType mimeType;
}

enum AssistantExportSaveResult { saved, cancelled, failed }

final assistantExportSaverProvider =
    Provider<
      Future<AssistantExportSaveResult> Function(
        String name,
        AssistantExportFormat format,
        Uint8List bytes,
      )
    >(
      (ref) => (name, format, bytes) async {
        final path = await FileSaver.instance.saveAs(
          name: name,
          bytes: bytes,
          fileExtension: format.extension,
          mimeType: format.mimeType,
        );
        if (path?.isNotEmpty ?? false) return AssistantExportSaveResult.saved;
        // The web implementation downloads directly and has no native picker.
        return kIsWeb
            ? AssistantExportSaveResult.failed
            : AssistantExportSaveResult.cancelled;
      },
    );

/// Show export choices only for a server-completed answer.
class AssistantAnswerExport extends StatelessWidget {
  const AssistantAnswerExport({required this.answer, super.key});

  final String answer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return TextButton.icon(
      onPressed: () => showCampusDialog<void>(
        context: context,
        builder: (context) => AssistantExportDocument.supports(answer)
            ? _AnswerExportDialog(
                document: AssistantExportDocument(
                  answer,
                  removedLink: l10n.assistantExportRemovedLink,
                ),
              )
            : AlertDialog(
                title: Text(l10n.assistantExportAnswer),
                content: Text(l10n.assistantExportTooLarge),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.assistantExportClose),
                  ),
                ],
              ),
      ),
      label: Text(l10n.assistantExportAnswer),
      icon: const Icon(Icons.download_outlined),
    );
  }
}

class _AnswerExportDialog extends ConsumerStatefulWidget {
  const _AnswerExportDialog({required this.document});

  final AssistantExportDocument document;

  @override
  ConsumerState<_AnswerExportDialog> createState() => _AnswerExportState();
}

class _AnswerExportState extends ConsumerState<_AnswerExportDialog> {
  bool _busy = false;
  bool _failed = false;

  Future<void> _save(AssistantExportFormat format, {int? tableIndex}) async {
    // A dismissed dialog stays mounted during its exit animation.
    final route = ModalRoute.of(context);
    if (_busy || route == null || !route.isCurrent) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final document = widget.document;
      final bytes = switch (format) {
        AssistantExportFormat.pdf => await document.pdf(
          title: context.l10n.assistantTitle,
        ),
        AssistantExportFormat.markdown => document.markdown(),
        AssistantExportFormat.csv => document.csv(tableIndex!),
      };
      if (!mounted || !route.isCurrent) return;
      final name = tableIndex == null
          ? 'campus-assistant-answer'
          : 'campus-assistant-table-${tableIndex + 1}';
      final result = await ref.read(assistantExportSaverProvider)(
        name,
        format,
        bytes,
      );
      if (!mounted || !route.isCurrent) return;
      switch (result) {
        case AssistantExportSaveResult.saved:
          Navigator.of(context).pop();
        case AssistantExportSaveResult.failed:
          setState(() => _failed = true);
        case AssistantExportSaveResult.cancelled:
          break;
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tables = widget.document.tables;
    return AlertDialog(
      title: Text(l10n.assistantExportAnswer),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.assistantExportScope),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) Text(l10n.assistantExportFailed),
          ListTile(
            enabled: !_busy,
            title: Text(l10n.assistantExportPdf),
            subtitle: Text(l10n.assistantExportFormulaHint),
            onTap: _busy ? null : () => _save(AssistantExportFormat.pdf),
          ),
          ListTile(
            enabled: !_busy,
            title: Text(l10n.assistantExportMarkdown),
            subtitle: Text(l10n.assistantExportFormulaHint),
            onTap: _busy ? null : () => _save(AssistantExportFormat.markdown),
          ),
          for (var index = 0; index < tables.length; index++)
            if (tables[index].isNotEmpty)
              ListTile(
                enabled: !_busy,
                title: Text(l10n.assistantExportTable(index + 1)),
                subtitle: Text(
                  tables[index].first.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: _busy
                    ? null
                    : () => _save(AssistantExportFormat.csv, tableIndex: index),
              ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.assistantExportClose),
        ),
      ],
    );
  }
}

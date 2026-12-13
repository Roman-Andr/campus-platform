import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';

const assistantDocumentMaxBytes = 5 * 1024 * 1024;

final assistantDocumentPickerProvider =
    Provider<Future<XFile?> Function(String label)>(
      (ref) =>
          (label) => openFile(
            acceptedTypeGroups: [
              XTypeGroup(
                label: label,
                extensions: const ['pdf', 'docx', 'txt'],
                mimeTypes: const [
                  'application/pdf',
                  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                  'text/plain',
                ],
                uniformTypeIdentifiers: const [
                  'com.adobe.pdf',
                  'org.openxmlformats.wordprocessingml.document',
                  'public.plain-text',
                ],
              ),
            ],
          ),
    );

typedef AssistantDocumentPreviewer = Future<AssistantDocumentPreview> Function({
  required AssistantDocumentFormat fileFormat,
  required List<int> body,
  CancelToken? cancelToken,
});

final assistantDocumentPreviewProvider = Provider<AssistantDocumentPreviewer>(
  (ref) => ref.watch(campusApiProvider).assistant.previewAssistantDocument,
);

class AssistantDocumentDraft {
  AssistantDocumentDraft({required this.name, required this.excerpt})
    : selectionId = const Uuid().v7();

  final String name;
  final String excerpt;
  // A local draft intent can distinguish selections without keeping raw
  // private text in the mutation-key cache.
  final String selectionId;
}

class AssistantDocumentFailure implements Exception {
  const AssistantDocumentFailure({this.tooLarge = false});

  final bool tooLarge;
}

AssistantDocumentFormat assistantDocumentFormat(XFile file) =>
    switch (file.name.split('.').last.toLowerCase()) {
      'pdf' => AssistantDocumentFormat.pdf,
      'docx' => AssistantDocumentFormat.docx,
      'txt' => AssistantDocumentFormat.txt,
      _ => throw const AssistantDocumentFailure(),
    };

Future<Uint8List> readAssistantDocument(XFile file, CancelToken cancel) async {
  if (await file.length() > assistantDocumentMaxBytes) {
    throw const AssistantDocumentFailure(tooLarge: true);
  }
  final data = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (cancel.isCancelled) throw const AssistantDocumentFailure();
    if (data.length + chunk.length > assistantDocumentMaxBytes) {
      throw const AssistantDocumentFailure(tooLarge: true);
    }
    data.add(chunk);
  }
  if (data.isEmpty) throw const AssistantDocumentFailure();
  return data.takeBytes();
}

class AssistantDocumentDialog extends StatefulWidget {
  const AssistantDocumentDialog({
    required this.name,
    required this.preview,
    super.key,
  });

  final String name;
  final AssistantDocumentPreview preview;

  @override
  State<AssistantDocumentDialog> createState() =>
      _AssistantDocumentDialogState();
}

class _AssistantDocumentDialogState extends State<AssistantDocumentDialog> {
  final _pages = <int>{};
  late final _text = TextEditingController(
    text: widget.preview.sections.first.text,
  );
  int _section = 0;
  String? _fragment;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _showPage(int index) => setState(() {
    _section = index;
    _text.text = widget.preview.sections[index].text;
  });

  String get _selected =>
      _fragment ??
      [
        for (final (index, section) in widget.preview.sections.indexed)
          if (_pages.contains(index)) section.text,
      ].join('\n\n');

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final current = widget.preview.sections[_section];
    final hasPages = current.page != null;
    final selected = _selected;
    final fits = selected.runes.length <= widget.preview.excerptMaxChars;
    return AlertDialog(
      title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.assistantDocumentPrivacy),
            if (hasPages) ...[
              DropdownButton<int>(
                value: _section,
                items: [
                  for (final (index, section)
                      in widget.preview.sections.indexed)
                    DropdownMenuItem(
                      value: index,
                      child: Text(l.assistantDocumentPage(section.page!)),
                    ),
                ],
                onChanged: (index) {
                  if (index != null) _showPage(index);
                },
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.assistantDocumentSelectPage),
                value: _pages.contains(_section),
                onChanged: current.text.isEmpty
                    ? null
                    : (on) => setState(() {
                        _fragment = null;
                        if (on == true) {
                          _pages.add(_section);
                        } else {
                          _pages.remove(_section);
                        }
                      }),
              ),
            ],
            if (current.text.isEmpty)
              Text(l.assistantDocumentNoText)
            else
              TextField(
                controller: _text,
                readOnly: true,
                minLines: 3,
                maxLines: 7,
                decoration: InputDecoration(
                  labelText: l.assistantDocumentPreview,
                ),
              ),
            ValueListenableBuilder(
              valueListenable: _text,
              builder: (context, value, _) => TextButton(
                onPressed:
                    !value.selection.isValid || value.selection.isCollapsed
                    ? null
                    : () => setState(() {
                        _pages.clear();
                        _fragment = value.selection.textInside(value.text);
                      }),
                child: Text(l.assistantDocumentUseSelection),
              ),
            ),
            if (!hasPages)
              TextButton(
                onPressed:
                    current.text.runes.length > widget.preview.excerptMaxChars
                    ? null
                    : () => setState(() => _fragment = current.text),
                child: Text(l.assistantDocumentUsePreview),
              ),
            if (selected.isNotEmpty) ...[
              Text(l.assistantDocumentSelected),
              SelectableText(
                fits ? selected : l.assistantDocumentExcerptTooLong,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.consentCancel),
        ),
        FilledButton(
          onPressed: selected.trim().isEmpty || !fits
              ? null
              : () => Navigator.pop(
                  context,
                  AssistantDocumentDraft(name: widget.name, excerpt: selected),
                ),
          child: Text(l.assistantDocumentAttachSelection),
        ),
      ],
    );
  }
}

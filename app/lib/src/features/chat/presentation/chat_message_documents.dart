import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';

/// Use the wire name so callers don't depend on whether codegen emits an enum.
String chatDocumentMediaType(ChatDocumentOutput doc) =>
    doc.toJson()['media_type'] as String;

typedef ChatDocumentSaver = Future<void> Function(
  String name,
  String type,
  Uint8List bytes,
);

final chatDocumentSaverProvider = Provider<ChatDocumentSaver>(
  (ref) => (name, type, bytes) async {
    final (extension, mime) = switch (type) {
      'application/pdf' => ('pdf', MimeType.pdf),
      'text/plain' => ('txt', MimeType.text),
      _ => throw const FormatException('Unsupported document type'),
    };
    final cleaned = name
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
        .trim();
    final prefix = cleaned.toLowerCase().endsWith('.$extension')
        ? cleaned.substring(0, cleaned.length - extension.length - 1)
        : cleaned;
    await FileSaver.instance.saveAs(
      name: prefix.isEmpty ? 'document' : prefix,
      bytes: bytes,
      fileExtension: extension,
      mimeType: mime,
    );
  },
);

/// The chat only renders metadata. Opening a saved file is the OS's job.
class ChatMessageDocuments extends StatelessWidget {
  const ChatMessageDocuments({
    required this.documents,
    required this.onSave,
    super.key,
  });

  final List<ChatDocumentOutput> documents;
  final ValueChanged<ChatDocumentOutput> onSave;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final doc in documents)
          ListTile(
            key: ValueKey(doc.id),
            leading: const Icon(Icons.description_outlined),
            title: Tooltip(
              message: doc.name,
              child: Text(
                doc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            subtitle: Text(
              '${chatDocumentMediaType(doc)} · ${l.chatDocumentBytes(doc.sizeBytes)}',
            ),
            trailing: IconButton(
              icon: const Icon(Icons.download_outlined),
              tooltip: l.chatDocumentSave,
              onPressed: () => onSave(doc),
            ),
          ),
      ],
    );
  }
}

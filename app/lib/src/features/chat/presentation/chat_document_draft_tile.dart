import 'package:material_ui/material_ui.dart';

import '../application/chat_document_draft.dart';

/// An unsent file is metadata only. The selected file is never rendered here.
class ChatDocumentDraftTile extends StatelessWidget {
  const ChatDocumentDraftTile({
    required this.draft,
    required this.sizeLabel,
    required this.removeLabel,
    required this.cancelLabel,
    required this.retryLabel,
    required this.onRemove,
    required this.onCancel,
    required this.onRetry,
    this.problemLabel,
    super.key,
  });

  final ChatDocumentDraft draft;
  final String Function(int bytes) sizeLabel;
  final String removeLabel;
  final String cancelLabel;
  final String retryLabel;
  final VoidCallback onRemove;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final String Function(ChatDocumentProblem problem)? problemLabel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      final file = draft.file;
      final problem = draft.problem;
      final error = problem == null ? null : problemLabel?.call(problem);
      final uploading = draft.phase == ChatDocumentPhase.uploading;
      if (file == null && error == null) return const SizedBox.shrink();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (file != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: Tooltip(
                message: file.name,
                child: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              subtitle: Text('${file.mimeType} · ${sizeLabel(file.size)}'),
              trailing: IconButton(
                tooltip: uploading ? cancelLabel : removeLabel,
                onPressed: uploading ? onCancel : onRemove,
                icon: Icon(uploading ? Icons.stop : Icons.close),
              ),
            ),
          if (uploading)
            LinearProgressIndicator(
              value: draft.progress,
              semanticsLabel: cancelLabel,
            ),
          if (error != null) Semantics(liveRegion: true, child: Text(error)),
          if (draft.phase == ChatDocumentPhase.failed)
            TextButton(onPressed: onRetry, child: Text(retryLabel)),
        ],
      );
    },
  );
}

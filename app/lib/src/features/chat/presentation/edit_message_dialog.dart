import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_config.dart';
import '../application/chat_history.dart';
import '../data/chat_api.dart';
import '../domain/chat.dart';
import 'chat_input_limit.dart';
import 'chat_labels.dart';

enum EditOutcome { saved, gone }

/// Owns the text controller for the whole route lifetime: disposing it as
/// soon as [showDialog] resolves would happen before the pop animation ends.
class EditMessageDialog extends ConsumerStatefulWidget {
  const EditMessageDialog({
    required this.chatId,
    required this.item,
    required this.history,
    super.key,
  });

  final String chatId;
  final ChatThreadItem item;
  final ChatHistory history;

  @override
  ConsumerState<EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends ConsumerState<EditMessageDialog> {
  late final TextEditingController _input;
  // One key for the whole dialog: a retry after a lost response repeats the
  // same operation instead of creating another edit.
  final _key = const Uuid().v7();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.item.text);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final text = _input.text;
    if (text.trim().isEmpty ||
        text.runes.length > ref.read(chatConfigProvider).maxMessageLength) {
      setState(() => _error = l10n.chatFailureInvalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final quoteRevision = widget.history.beginQuoteRequest();
      final updated = await ref
          .read(chatApiProvider)
          .editMessage(
            widget.chatId,
            widget.item.id!,
            text: text,
            idempotencyKey: _key,
          );
      if (!mounted) return;
      await widget.history.applyMessage(updated, quoteRevision: quoteRevision);
      if (!mounted) return;
      Navigator.of(context).pop(EditOutcome.saved);
    } on Object catch (failure) {
      if (!mounted) return;
      if (widget.history.reportAccessDenial(failure)) {
        Navigator.of(context).pop();
        return;
      }
      final gone =
          failure is ProblemFailure &&
          (failure.status == 404 ||
              failure.code == ProblemCode.chatMessageDeleted);
      if (gone) {
        await widget.history.removeMessage(
          widget.item.id!,
          sequence: widget.item.sequence,
          version: widget.item.version,
        );
        if (!mounted) return;
        Navigator.of(context).pop(EditOutcome.gone);
        return;
      }
      setState(() {
        _busy = false;
        _error = chatFailureMessage(l10n, failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.chatEditTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('chat-edit-input'),
            controller: _input,
            autofocus: true,
            minLines: 1,
            maxLines: 5,
            inputFormatters: [
              ChatMessageLengthFormatter(
                ref.read(chatConfigProvider).maxMessageLength,
              ),
            ],
            decoration: InputDecoration(hintText: l10n.chatInputHint),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: CampusSpace.sm),
              child: Text(
                _error!,
                key: const Key('chat-edit-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('chat-edit-cancel'),
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.chatCancel),
        ),
        FilledButton(
          key: const Key('chat-edit-save'),
          onPressed: _busy ? null : _save,
          child: Text(l10n.chatSave),
        ),
      ],
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chats.dart';

class ChatSummarySettingsButton extends ConsumerStatefulWidget {
  const ChatSummarySettingsButton({required this.chat, super.key});

  final ChatOutput chat;

  @override
  ConsumerState<ChatSummarySettingsButton> createState() =>
      _ChatSummarySettingsButtonState();
}

class _ChatSummarySettingsButtonState
    extends ConsumerState<ChatSummarySettingsButton> {
  bool _busy = false;

  Future<void> _showSettings() async {
    final enabled = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.chatSummarySettings),
        content: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.l10n.chatSummarySwitch),
          subtitle: Text(context.l10n.chatSummarySharing),
          value: widget.chat.summaryEnabled,
          onChanged: (value) => Navigator.of(context).pop(value),
        ),
      ),
    );
    if (enabled == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(campusApiProvider)
          .chats
          .updateChatSummarySettings(
            chatId: widget.chat.id,
            body: ChatSummarySettings(enabled: enabled),
          );
      if (!mounted) return;
      ref.invalidate(chatProvider(widget.chat.id));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(apiFailureMessage(context.l10n, error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.l10n.chatSummarySettings,
    icon: const Icon(Icons.settings_outlined),
    onPressed: _busy ? null : _showSettings,
  );
}

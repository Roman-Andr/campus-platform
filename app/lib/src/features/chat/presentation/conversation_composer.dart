import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import 'chat_input_limit.dart';

class ConversationComposer extends StatelessWidget {
  const ConversationComposer({
    required this.input,
    required this.maxLength,
    required this.canAttach,
    required this.onAttach,
    required this.onSend,
    this.group = false,
    this.quote,
    this.attachments,
    super.key,
  });

  final TextEditingController input;
  final int maxLength;
  final bool canAttach;
  final ValueChanged<bool> onAttach;
  final VoidCallback onSend;
  final bool group;
  final Widget? quote;
  final Widget? attachments;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(CampusSpace.sm),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final theme = Theme.of(context);
              final textStyle = theme.textTheme.bodyLarge;
              final lineHeight =
                  MediaQuery.textScalerOf(context)
                      .scale(textStyle?.fontSize ?? CampusSpace.md) *
                  (textStyle?.height ?? 1.5);
              final lines =
                  ((constraints.maxHeight - CampusSpace.xl) / lineHeight)
                      .floor()
                      .clamp(1, 5);
              return Column(
                mainAxisSize: MainAxisSize.min,
                spacing: CampusSpace.sm,
                children: [
                  if (quote != null || attachments != null)
                    Flexible(
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          spacing: CampusSpace.sm,
                          children: [?quote, ?attachments],
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      PopupMenuButton<bool>(
                        key: const Key('chat-attach'),
                        tooltip: l10n.chatPhotoAdd,
                        enabled: canAttach,
                        onSelected: onAttach,
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            key: const Key('chat-attach-gallery'),
                            value: false,
                            child: ListTile(
                              leading: const Icon(Icons.photo_library_outlined),
                              title: Text(l10n.photoChoose),
                            ),
                          ),
                          PopupMenuItem(
                            key: const Key('chat-attach-camera'),
                            value: true,
                            child: ListTile(
                              leading: const Icon(Icons.photo_camera_outlined),
                              title: Text(l10n.photoTake),
                            ),
                          ),
                        ],
                        icon: const Icon(Icons.attach_file),
                      ),
                      Expanded(
                        child: TextField(
                          key: const Key('chat-input'),
                          controller: input,
                          minLines: 1,
                          maxLines: lines,
                          textInputAction: TextInputAction.newline,
                          inputFormatters: [
                            ChatMessageLengthFormatter(maxLength),
                          ],
                          decoration: InputDecoration(
                            hintText: group
                                ? l10n.chatGroupInputHint
                                : l10n.chatInputHint,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: CampusSpace.sm),
                      IconButton.filled(
                        key: const Key('chat-send'),
                        tooltip: l10n.chatSend,
                        onPressed: onSend,
                        icon: const Icon(Icons.send),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

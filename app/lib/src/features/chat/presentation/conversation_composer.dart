import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import 'chat_input_limit.dart';

enum _AttachmentSource { gallery, camera, document, voice }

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
    this.documentAttachment,
    this.voiceAttachment,
    this.attachTooltip,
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
  final ({String label, VoidCallback onPick})? documentAttachment;
  final ({String label, VoidCallback onPick})? voiceAttachment;
  final String? attachTooltip;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(CampusSpace.sm),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final theme = Theme.of(context);
              final colors = theme.colorScheme;
              final textStyle = theme.textTheme.bodyLarge;
              final compact = constraints.maxHeight < 3 * CampusGeometry.target;
              final inputPadding = compact
                  ? const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: CampusSpace.sm,
                    )
                  : const EdgeInsets.fromLTRB(12, 16, 12, 8);
              final hasExtras = quote != null || attachments != null;
              final lineHeight =
                  MediaQuery.textScalerOf(context)
                      .scale(textStyle?.fontSize ?? CampusSpace.md) *
                  (textStyle?.height ?? 1.5);
              // A long draft can scroll within the field. Leave room for the
              // quote and attachment controls when they share this composer.
              final extrasRoom = hasExtras
                  ? CampusGeometry.target + CampusSpace.sm
                  : 0;
              final maxInputHeight = (constraints.maxHeight - extrasRoom)
                  .clamp(
                    lineHeight + inputPadding.vertical,
                    5 * lineHeight + inputPadding.vertical,
                  )
                  .toDouble();
              final controlShape = RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
              );
              final inputBorder = OutlineInputBorder(
                borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
                borderSide: BorderSide(color: colors.outline),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasExtras)
                    Flexible(
                      child: SingleChildScrollView(
                        primary: false,
                        padding: const EdgeInsets.only(bottom: CampusSpace.sm),
                        child: Column(
                          spacing: CampusSpace.sm,
                          children: [?quote, ?attachments],
                        ),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        PopupMenuButton<_AttachmentSource>(
                          key: const Key('chat-attach'),
                          tooltip: attachTooltip ?? l10n.chatPhotoAdd,
                          style: IconButton.styleFrom(
                            shape: controlShape,
                            backgroundColor: colors.surfaceContainerHighest,
                          ),
                          enabled:
                              canAttach ||
                              documentAttachment != null ||
                              voiceAttachment != null,
                          onSelected: (source) {
                            switch (source) {
                              case _AttachmentSource.gallery:
                                onAttach(false);
                              case _AttachmentSource.camera:
                                onAttach(true);
                              case _AttachmentSource.document:
                                documentAttachment?.onPick();
                              case _AttachmentSource.voice:
                                voiceAttachment?.onPick();
                            }
                          },
                          itemBuilder: (context) => [
                            if (canAttach)
                              PopupMenuItem(
                                key: const Key('chat-attach-gallery'),
                                value: _AttachmentSource.gallery,
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  title: Text(l10n.photoChoose),
                                ),
                              ),
                            if (canAttach)
                              PopupMenuItem(
                                key: const Key('chat-attach-camera'),
                                value: _AttachmentSource.camera,
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.photo_camera_outlined,
                                  ),
                                  title: Text(l10n.photoTake),
                                ),
                              ),
                            if (documentAttachment case final document?)
                              PopupMenuItem(
                                key: const Key('chat-attach-document'),
                                value: _AttachmentSource.document,
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.description_outlined,
                                  ),
                                  title: Text(document.label),
                                ),
                              ),
                            if (voiceAttachment case final voice?)
                              PopupMenuItem(
                                key: const Key('chat-attach-voice'),
                                value: _AttachmentSource.voice,
                                child: ListTile(
                                  leading: const Icon(Icons.mic_none),
                                  title: Text(voice.label),
                                ),
                              ),
                          ],
                          icon: Transform.rotate(
                            angle: math.pi / 4,
                            child: const Icon(Icons.attach_file),
                          ),
                        ),
                        Expanded(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: maxInputHeight,
                            ),
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.enter,
                                  control: true,
                                  includeRepeats: false,
                                ): onSend,
                              },
                              child: TextField(
                                key: const Key('chat-input'),
                                controller: input,
                                minLines: 1,
                                maxLines: null,
                                textInputAction: TextInputAction.newline,
                                inputFormatters: [
                                  ChatMessageLengthFormatter(maxLength),
                                ],
                                decoration: InputDecoration(
                                  hintText: group
                                      ? l10n.chatGroupInputHint
                                      : l10n.chatInputHint,
                                  isDense: true,
                                  contentPadding: inputPadding,
                                  hintMaxLines: 1,
                                  border: inputBorder,
                                  enabledBorder: inputBorder,
                                  focusedBorder: inputBorder.copyWith(
                                    borderSide: BorderSide(
                                      color: colors.primary,
                                      width: CampusGeometry.focusWidth,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: CampusSpace.sm),
                        IconButton.filled(
                          key: const Key('chat-send'),
                          tooltip: l10n.chatSend,
                          onPressed: onSend,
                          style: IconButton.styleFrom(shape: controlShape),
                          icon: const Icon(Icons.near_me_outlined),
                        ),
                      ],
                    ),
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

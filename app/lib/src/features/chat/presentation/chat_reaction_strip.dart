import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_reaction_overlay.dart';

String _label(AppLocalizations l10n, ChatReactionChoice choice) =>
    switch (choice) {
      ChatReactionChoice.like => l10n.chatReactionLike,
      ChatReactionChoice.love => l10n.chatReactionLove,
      ChatReactionChoice.laugh => l10n.chatReactionLaugh,
      ChatReactionChoice.wow => l10n.chatReactionWow,
      ChatReactionChoice.sad => l10n.chatReactionSad,
    };

String _glyph(ChatReactionChoice choice) => switch (choice) {
  ChatReactionChoice.like => '👍',
  ChatReactionChoice.love => '❤️',
  ChatReactionChoice.laugh => '😂',
  ChatReactionChoice.wow => '😮',
  ChatReactionChoice.sad => '😢',
};

Future<ChatReactionChoice?> pickChatReaction(BuildContext context) =>
    showModalBottomSheet<ChatReactionChoice>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      sheetAnimationStyle: CampusMotion.modalStyle(context),
      builder: (context) {
        final l10n = context.l10n;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final choice in ChatReactionChoice.values)
                  ListTile(
                    key: ValueKey('chat-react-${choice.name}'),
                    leading: ExcludeSemantics(child: Text(_glyph(choice))),
                    title: Text(_label(l10n, choice)),
                    onTap: () => Navigator.of(context).pop(choice),
                  ),
              ],
            ),
          ),
        );
      },
    );

class ChatReactionStrip extends StatefulWidget {
  const ChatReactionStrip({
    required this.overlay,
    required this.id,
    required this.blocked,
    required this.onChoose,
    super.key,
  });

  final ChatReactionOverlay overlay;
  final String id;
  final bool blocked;
  final ValueChanged<ChatReactionChoice?> onChoose;

  @override
  State<ChatReactionStrip> createState() => _ChatReactionStripState();
}

class _ChatReactionStripState extends State<ChatReactionStrip> {
  @override
  void initState() {
    super.initState();
    widget.overlay.mount(widget.id);
  }

  @override
  void didUpdateWidget(ChatReactionStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overlay != widget.overlay || oldWidget.id != widget.id) {
      oldWidget.overlay.unmount(oldWidget.id);
      widget.overlay.mount(widget.id);
    }
  }

  @override
  void dispose() {
    widget.overlay.unmount(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.overlay,
      builder: (context, _) {
        final summary = widget.overlay.summary(widget.id);
        if (summary == null || summary.counts.isEmpty) {
          return const SizedBox.shrink();
        }
        return Wrap(
          spacing: CampusSpace.xs,
          children: [
            for (final (:choice, :count) in summary.counts)
              _chip(l10n, choice, count, summary.own == choice),
          ],
        );
      },
    );
  }

  Widget _chip(
    AppLocalizations l10n,
    ChatReactionChoice choice,
    int count,
    bool selected,
  ) {
    final enabled =
        !widget.overlay.busy(widget.id) && (!widget.blocked || selected);
    final label = l10n.chatReactionCountLabel(_label(l10n, choice), count);
    void choose() => widget.onChoose(selected ? null : choice);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      onTap: enabled ? choose : null,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: FilterChip(
          key: ValueKey('chat-reaction-${widget.id}-${choice.name}'),
          label: Text('${_glyph(choice)} $count'),
          selected: selected,
          onSelected: enabled ? (_) => choose() : null,
        ),
      ),
    );
  }
}

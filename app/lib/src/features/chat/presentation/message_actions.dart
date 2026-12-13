import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

enum MessageAction { reply, react, edit, delete, report, forward, pin, unpin }

Future<MessageAction?> showMessageActions(
  BuildContext context,
  List<MessageAction> actions, {
  Future<MessageAction?>? pinAction,
}) => showModalBottomSheet<MessageAction>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: CampusMotion.modalStyle(context),
  builder: (context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: CampusSpace.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions) _actionTile(context, action),
            if (pinAction != null)
              FutureBuilder<MessageAction?>(
                future: pinAction,
                builder: (context, snapshot) => snapshot.data == null
                    ? const SizedBox.shrink()
                    : _actionTile(context, snapshot.data!),
              ),
          ],
        ),
      ),
    );
  },
);

Widget _actionTile(BuildContext context, MessageAction action) {
  final l10n = context.l10n;
  return ListTile(
    key: ValueKey('chat-action-${action.name}'),
    leading: Icon(switch (action) {
      MessageAction.reply => Icons.reply,
      MessageAction.react => Icons.add_reaction_outlined,
      MessageAction.edit => Icons.edit_outlined,
      MessageAction.delete => Icons.delete_outline,
      MessageAction.report => Icons.flag_outlined,
      MessageAction.forward => Icons.forward_outlined,
      MessageAction.pin => Icons.push_pin_outlined,
      MessageAction.unpin => Icons.push_pin,
    }),
    title: Text(switch (action) {
      MessageAction.reply => l10n.chatReply,
      MessageAction.react => l10n.chatReact,
      MessageAction.edit => l10n.chatEdit,
      MessageAction.delete => l10n.chatDelete,
      MessageAction.report => l10n.complaintAction,
      MessageAction.forward => l10n.chatForwardAction,
      MessageAction.pin => l10n.chatPinMessage,
      MessageAction.unpin => l10n.chatUnpinMessage,
    }),
    onTap: () => Navigator.of(context).pop(action),
  );
}

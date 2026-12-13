import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';

enum MessageAction { reply, react, edit, delete, report }

Future<MessageAction?> showMessageActions(
  BuildContext context,
  List<MessageAction> actions,
) => showModalBottomSheet<MessageAction>(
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
        padding: const EdgeInsets.only(bottom: CampusSpace.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              ListTile(
                key: ValueKey('chat-action-${action.name}'),
                leading: Icon(switch (action) {
                  MessageAction.reply => Icons.reply,
                  MessageAction.react => Icons.add_reaction_outlined,
                  MessageAction.edit => Icons.edit_outlined,
                  MessageAction.delete => Icons.delete_outline,
                  MessageAction.report => Icons.flag_outlined,
                }),
                title: Text(switch (action) {
                  MessageAction.reply => l10n.chatReply,
                  MessageAction.react => l10n.chatReact,
                  MessageAction.edit => l10n.chatEdit,
                  MessageAction.delete => l10n.chatDelete,
                  MessageAction.report => l10n.complaintAction,
                }),
                onTap: () => Navigator.of(context).pop(action),
              ),
          ],
        ),
      ),
    );
  },
);

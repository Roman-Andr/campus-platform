import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../application/chats.dart';
import 'chat_labels.dart';

class ChatMembersSheet extends ConsumerWidget {
  const ChatMembersSheet({required this.chatId, super.key});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final denied = ref.watch(
      chatAccessProvider.select((denials) => denials.containsKey(chatId)),
    );
    final provider = chatMembersProvider(chatId);
    return Padding(
      padding: CampusSpace.page,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeading(title: l10n.chatGroupMembers),
          if (denied)
            InlineNotice(message: l10n.chatNotFound, tone: NoticeTone.error)
          else
            ref
                .watch(provider)
                .when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => InlineNotice(
                    message: chatFailureMessage(l10n, error),
                    tone: NoticeTone.error,
                    action: TextButton(
                      onPressed: () => ref.invalidate(provider),
                      child: Text(l10n.errorRetry),
                    ),
                  ),
                  data: (members) => Column(
                    children: [
                      for (final member in members)
                        _MemberRow(
                          name: '${member.firstName} ${member.lastName}'.trim(),
                          organizer: member.isOrganizer,
                        ),
                    ],
                  ),
                ),
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.name, required this.organizer});

  final String name;
  final bool organizer;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: CampusSpace.sm),
    child: ListTile(
      leading: ExcludeSemantics(child: CampusAvatar(label: name)),
      title: Text(name),
      subtitle: organizer ? Text(context.l10n.chatGroupOrganizer) : null,
    ),
  );
}

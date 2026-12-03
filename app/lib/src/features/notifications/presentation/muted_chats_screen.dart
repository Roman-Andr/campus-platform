import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../chat/presentation/chat_labels.dart';
import '../../profile/application/my_profile.dart';
import '../application/muted_chats.dart';
import '../application/notification_settings.dart';
import 'notification_settings_labels.dart';

class MutedChatsScreen extends ConsumerStatefulWidget {
  const MutedChatsScreen({super.key});

  @override
  ConsumerState<MutedChatsScreen> createState() => _MutedChatsScreenState();
}

class _MutedChatsScreenState extends ConsumerState<MutedChatsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    await ref.read(notificationSettingsProvider.notifier).reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = ref.watch(notificationSettingsProvider);
    final chats = ref.watch(mutedChatsProvider);
    final myId = ref.watch(
      myProfileProvider.select((value) => value.value?.id),
    );
    final error = settings.error ?? chats.error;
    final items = chats.value ?? [];
    return FlowScaffold(
      title: l10n.notificationSettingsMutedChats,
      onRefresh: _refresh,
      children: [
        if (settings.isLoading ||
            settings.value?.busy == true ||
            chats.isLoading)
          const LinearProgressIndicator()
        else if (error != null)
          StatePanel(
            title: l10n.notificationSettingsMutedChatsFailed,
            description: notificationSettingsFailure(l10n, error),
            icon: Icons.error_outline,
            action: FilledButton.tonal(
              onPressed: () => unawaited(_refresh()),
              child: Text(l10n.errorRetry),
            ),
          )
        else if (items.isEmpty)
          StatePanel(
            title: l10n.notificationSettingsMutedChatsEmpty,
            description: l10n.notificationSettingsMutedChatsDescription,
            icon: Icons.notifications_off_outlined,
          )
        else
          for (final chat in items)
            Builder(
              builder: (context) {
                final name = chatDisplayName(l10n, chat, myId);
                final detail =
                    chatListingContext(chat, name) ??
                    chatGroupLabel(l10n, chat.kind);
                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    key: ValueKey('muted-chat-${chat.id}'),
                    leading: const Icon(Icons.notifications_off_outlined),
                    title: Text(name),
                    subtitle: detail == null ? null : Text(detail),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(
                      AppRoutes.chatNotificationSettingsOf(chat.id),
                    ),
                  ),
                );
              },
            ),
      ],
    );
  }
}

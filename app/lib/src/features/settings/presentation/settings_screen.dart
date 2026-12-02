import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../application/settings_controller.dart';
import 'settings_preference_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsControllerProvider).value;
    final signedIn =
        ref.watch(authStatusProvider).value ==
        AuthenticationStatus.authenticated;

    return FlowScaffold(
      title: l10n.settingsTitle,
      footer: [
        if (signedIn)
          OutlinedButton.icon(
            key: const Key('sign-out'),
            onPressed: () => unawaited(ref.read(authServiceProvider).signOut()),
            icon: const Icon(Icons.logout),
            label: Text(l10n.signOut),
          ),
      ],
      children: [
        _SettingsLink(
          title: l10n.settingsAppearance,
          subtitle: settings == null
              ? null
              : l10n.settingsAppearanceSummary(
                  paletteLabel(l10n, settings.paletteId),
                  themeModeLabel(l10n, settings.themeMode),
                ),
          icon: Icons.palette_outlined,
          path: AppRoutes.appearance,
        ),
        _SettingsLink(
          title: l10n.settingsLanguage,
          subtitle: settings == null
              ? null
              : languageLabel(l10n, settings.language),
          icon: Icons.language,
          path: AppRoutes.settingsLanguage,
        ),
        if (signedIn) ...[
          _SettingsLink(
            title: l10n.notificationsTitle,
            subtitle: l10n.settingsNotificationInbox,
            icon: Icons.notifications_outlined,
            path: AppRoutes.notifications,
          ),
          _SettingsLink(
            title: l10n.notificationSettingsTitle,
            icon: Icons.notifications_active_outlined,
            path: AppRoutes.notificationSettings,
          ),
          FormSection(
            title: l10n.settingsPrivacy,
            child: Column(
              children: [
                _SettingsLink(
                  title: l10n.messagePolicyTitle,
                  icon: Icons.chat_bubble_outline,
                  path: AppRoutes.messagePolicy,
                ),
                const SizedBox(height: CampusSpace.sm),
                _SettingsLink(
                  title: l10n.blockedUsersTitle,
                  icon: Icons.block,
                  path: AppRoutes.blockedUsers,
                ),
              ],
            ),
          ),
          FormSection(
            title: l10n.settingsAccount,
            child: Column(
              children: [
                _SettingsLink(
                  title: l10n.profileEmails,
                  icon: Icons.alternate_email,
                  path: AppRoutes.profileEmails,
                ),
                const SizedBox(height: CampusSpace.sm),
                _SettingsLink(
                  key: const Key('devices'),
                  title: l10n.devicesTitle,
                  icon: Icons.devices,
                  path: AppRoutes.devices,
                ),
              ],
            ),
          ),
          _SettingsLink(
            key: const Key('consents'),
            title: l10n.consentDocuments,
            icon: Icons.description_outlined,
            path: AppRoutes.consents,
          ),
        ],
      ],
    );
  }
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink({
    required this.title,
    required this.icon,
    required this.path,
    this.subtitle,
    super.key,
  });

  final String title;
  final IconData icon;
  final String path;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      leading: CircleAvatar(child: Icon(icon)),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(path),
    ),
  );
}

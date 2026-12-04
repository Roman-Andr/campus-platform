import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../auth/presentation/sign_out.dart';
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
      titleStyle: Theme.of(context).textTheme.headlineSmall,
      children: [
        _SettingsGroup(
          links: [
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
              accent: true,
            ),
            _SettingsLink(
              title: l10n.keyboardHelpTitle,
              icon: Icons.keyboard_outlined,
              path: AppRoutes.keyboardHelp,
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
            ],
          ],
        ),
        if (signedIn) ...[
          _SettingsGroup(
            title: l10n.settingsPrivacy,
            links: [
              _SettingsLink(
                title: l10n.messagePolicyTitle,
                icon: Icons.chat_bubble_outline,
                path: AppRoutes.messagePolicy,
              ),
              _SettingsLink(
                title: l10n.blockedUsersTitle,
                icon: Icons.block,
                path: AppRoutes.blockedUsers,
              ),
            ],
          ),
          _SettingsGroup(
            title: l10n.settingsAccount,
            links: [
              _SettingsLink(
                title: l10n.profileEmails,
                icon: Icons.alternate_email,
                path: AppRoutes.profileEmails,
              ),
              _SettingsLink(
                key: const Key('devices'),
                title: l10n.devicesTitle,
                icon: Icons.devices,
                path: AppRoutes.devices,
              ),
              _SettingsLink(
                key: const Key('consents'),
                title: l10n.consentDocuments,
                icon: Icons.description_outlined,
                path: AppRoutes.consents,
                accent: true,
              ),
              _SettingsLink(
                title: l10n.calendarSubscriptionTitle,
                icon: Icons.calendar_month_outlined,
                path: AppRoutes.calendarSubscription,
              ),
              _SettingsLink(
                title: l10n.dataExportTitle,
                icon: Icons.archive_outlined,
                path: AppRoutes.dataExports,
              ),
            ],
          ),
          OutlinedButton.icon(
            key: const Key('sign-out'),
            onPressed: () => signOut(context, ref.read(authServiceProvider)),
            icon: const Icon(Icons.logout),
            label: Text(l10n.signOut),
          ),
          OutlinedButton.icon(
            onPressed: () => context.push(AppRoutes.accountDeletion),
            icon: const Icon(Icons.person_remove_outlined),
            label: Text(l10n.accountDeletionTitle),
          ),
        ],
      ],
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.links, this.title});

  final List<Widget> links;
  final String? title;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title case final heading?) SectionHeading(title: heading),
      Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: ListTile.divideTiles(
            context: context,
            color: Theme.of(context).colorScheme.outlineVariant
                .withValues(alpha: 0.5),
            tiles: links,
          ).toList(),
        ),
      ),
    ],
  );
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink({
    required this.title,
    required this.icon,
    required this.path,
    this.subtitle,
    this.accent = false,
    super.key,
  });

  final String title;
  final IconData icon;
  final String path;
  final String? subtitle;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final largeText =
        MediaQuery.textScalerOf(context).scale(CampusSpace.md) > CampusSpace.lg;
    return ListTile(
      minTileHeight: CampusGeometry.target,
      minVerticalPadding: CampusSpace.sm,
      minLeadingWidth: 0,
      contentPadding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
      leading: largeText
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: accent
                    ? colors.tertiaryContainer
                    : colors.secondaryContainer,
                borderRadius: BorderRadius.circular(CampusSpace.sm),
              ),
              child: Padding(
                padding: const EdgeInsets.all(CampusSpace.sm),
                child: Icon(
                  icon,
                  color: accent
                      ? colors.onTertiaryContainer
                      : colors.onSecondaryContainer,
                ),
              ),
            ),
      titleTextStyle: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: largeText ? null : const Icon(Icons.chevron_right),
      onTap: () => context.push(path),
    );
  }
}

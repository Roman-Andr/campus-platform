import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

/// Registry order is also the StatefulShellRoute branch order.
enum CampusDestination {
  home(homeLocation, Icons.home_outlined, Icons.home),
  tasks(tasksLocation, Icons.checklist_outlined, Icons.checklist),
  chats(chatsLocation, Icons.chat_bubble_outline, Icons.chat_bubble),
  profile(profileLocation, Icons.person_outline, Icons.person);

  static const homeLocation = '/';
  static const tasksLocation = '/my-listings';
  static const chatsLocation = '/chats';
  static const profileLocation = '/profile';

  const CampusDestination(this.location, this.icon, this.selectedIcon);
  final String location;
  final IconData icon;
  final IconData selectedIcon;

  String label(AppLocalizations l10n) => switch (this) {
    home => l10n.shellHome,
    tasks => l10n.shellTasks,
    chats => l10n.chatsTitle,
    profile => l10n.profileTitle,
  };
}

import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';

class KeyboardHelpScreen extends StatelessWidget {
  const KeyboardHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return FlowScaffold(
      title: l10n.keyboardHelpTitle,
      children: [
        for (final (label, keys) in [
          (l10n.keyboardMove, 'Tab / Shift+Tab'),
          (l10n.keyboardActivate, l10n.keyboardActivateKeys),
          (l10n.keyboardDismiss, 'Esc'),
          (l10n.keyboardSearch, '/ · Ctrl+K'),
          (l10n.shellCreate, l10n.keyboardCreateKeys),
          (l10n.chatSend, 'Ctrl+Enter'),
        ])
          ListTile(title: Text(label), subtitle: Text(keys)),
      ],
    );
  }
}

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/home/presentation/create_actions_sheet.dart';
import '../design_system/components/components.dart';

const createListingShortcut = SingleActivator(
  LogicalKeyboardKey.keyN,
  control: true,
  alt: true,
  includeRepeats: false,
);

Future<void> showCreateActions(BuildContext context) async {
  final location = await showCampusSheet<String>(
    context: context,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: CreateActionsSheet(
        onChoose: (location) => Navigator.of(sheetContext).pop(location),
      ),
    ),
  );
  if (location != null && context.mounted) {
    await context.push<void>(location);
  }
}

/// Slash is a shortcut only when it would not enter text into an editor.
class SearchShortcuts extends StatelessWidget {
  const SearchShortcuts({
    required this.onSearch,
    required this.child,
    super.key,
  });

  final VoidCallback? onSearch;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(
        LogicalKeyboardKey.keyK,
        control: true,
        includeRepeats: false,
      ): ?onSearch,
    },
    child: Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (onSearch == null ||
            event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.slash ||
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isAltPressed ||
            HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isShiftPressed ||
            FocusManager.instance.primaryFocus?.context
                    ?.findAncestorWidgetOfExactType<EditableText>() !=
                null) {
          return KeyEventResult.ignored;
        }
        onSearch!();
        return KeyEventResult.handled;
      },
      child: child,
    ),
  );
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../application/sign_in_flow.dart';

class TelegramLinkChoice extends ConsumerWidget {
  const TelegramLinkChoice({required this.busy, super.key});

  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(
      signInFlowProvider.select((draft) => draft.linkTelegram),
    );
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: link,
      onChanged: busy
          ? null
          : (value) => ref
                .read(signInFlowProvider.notifier)
                .linkTelegram(value ?? false),
      title: Text(context.l10n.telegramLinkAtSignIn),
    );
  }
}

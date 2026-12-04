import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/telegram/telegram_mini_app.dart';
import '../../auth/presentation/auth_failure_message.dart';

final _telegramStatusProvider = FutureProvider.autoDispose<TelegramLinkStatus>(
  (ref) => ref.watch(campusApiProvider).profile.getTelegramLink(),
);

class TelegramProfileTile extends ConsumerStatefulWidget {
  const TelegramProfileTile({super.key});

  @override
  ConsumerState<TelegramProfileTile> createState() =>
      _TelegramProfileTileState();
}

class _TelegramProfileTileState extends ConsumerState<TelegramProfileTile> {
  bool _busy = false;
  String? _error;

  Future<void> _changeLink({
    required bool linked,
    required String? initData,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ref.read(campusApiProvider).profile;
      if (linked) {
        await api.deleteTelegramLink();
      } else if (initData != null) {
        await api.createTelegramLink(
          body: TelegramLaunchInput(initData: initData),
        );
      }
      if (!mounted) return;
      ref.invalidate(_telegramStatusProvider);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = authFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final initData = ref.watch(telegramMiniAppProvider)?.initData;
    final status = ref.watch(_telegramStatusProvider).value;
    if (status == null ||
        (!status.linked &&
            (!status.enabled || initData == null || initData.isEmpty))) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    return ListTile(
      leading: const Icon(Icons.send_outlined),
      title: Text(l10n.telegramProfileTitle),
      subtitle: Text(
        _error ??
            (status.linked
                ? l10n.telegramProfileLinked
                : l10n.telegramProfileUnlinked),
      ),
      trailing: TextButton(
        onPressed: _busy
            ? null
            : () => _changeLink(linked: status.linked, initData: initData),
        child: Text(status.linked ? l10n.telegramUnlink : l10n.telegramLink),
      ),
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../auth/presentation/auth_failure_message.dart';

final telegramStatusProvider = FutureProvider.autoDispose
    .family<TelegramLinkStatus, String>(
      (ref, _) => ref.watch(campusApiProvider).profile.getTelegramLink(),
    );

class TelegramProfileTile extends ConsumerStatefulWidget {
  const TelegramProfileTile({
    required this.userId,
    required this.linked,
    required this.initData,
    super.key,
  });

  final String userId;
  final bool linked;
  final String? initData;

  @override
  ConsumerState<TelegramProfileTile> createState() =>
      _TelegramProfileTileState();
}

class _TelegramProfileTileState extends ConsumerState<TelegramProfileTile> {
  bool _busy = false;
  String? _error;

  Future<void> _changeLink() async {
    final userId = widget.userId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ref.read(campusApiProvider).profile;
      if (widget.linked) {
        await api.deleteTelegramLink();
      } else if (widget.initData case final initData?) {
        await api.createTelegramLink(
          body: TelegramLaunchInput(initData: initData),
        );
      }
      if (!mounted) return;
      ref.invalidate(telegramStatusProvider(userId));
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
    final l10n = context.l10n;
    return ListTile(
      leading: const Icon(Icons.send_outlined),
      title: Text(l10n.telegramProfileTitle),
      subtitle: Text(
        _error ??
            (widget.linked
                ? l10n.telegramProfileLinked
                : l10n.telegramProfileUnlinked),
      ),
      trailing: TextButton(
        onPressed: _busy ? null : _changeLink,
        child: Text(widget.linked ? l10n.telegramUnlink : l10n.telegramLink),
      ),
    );
  }
}

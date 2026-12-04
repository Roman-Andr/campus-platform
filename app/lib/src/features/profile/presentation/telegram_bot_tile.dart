import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../application/my_profile.dart';

final telegramBotStatusProvider = FutureProvider.autoDispose
    .family<TelegramBotStatus, String>((ref, _) {
      ref.watch(
        myProfileProvider.select(
          (profile) => profile.value?.crossBorderTransferAllowed,
        ),
      );
      return ref.watch(campusApiProvider).profile.getTelegramBot();
    }, retry: (_, _) => null);

class TelegramBotTile extends ConsumerStatefulWidget {
  const TelegramBotTile({required this.userId, super.key});

  final String userId;

  @override
  ConsumerState<TelegramBotTile> createState() => _TelegramBotTileState();
}

class _TelegramBotTileState extends ConsumerState<TelegramBotTile>
    with WidgetsBindingObserver {
  final _code = TextEditingController();
  Uri? _link;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() => ref.invalidate(telegramBotStatusProvider(widget.userId));

  Future<void> _perform(Future<void> Function(ProfileClient) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(ref.read(campusApiProvider).profile);
      if (mounted) _refresh();
    } on Object catch (error) {
      if (mounted) {
        final l10n = context.l10n;
        setState(() {
          _error = switch (ApiFailure.from(error)) {
            ProblemFailure(
              code: ProblemCodeKnown(
                value: ProblemCodeValue.telegramBotLinkInvalid,
              ),
            ) =>
              l10n.telegramBotInvalidCode,
            ProblemFailure(
              code: ProblemCodeKnown(
                value: ProblemCodeValue.telegramBotConsentRequired,
              ),
            ) =>
              l10n.telegramBotConsentRequired,
            _ => apiFailureMessage(l10n, error),
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createLink() => _perform((api) async {
    final link = await api.createTelegramBotLink();
    if (mounted) {
      _code.clear();
      _link = Uri.parse(link.url);
    }
  });

  Future<void> _confirm() => _perform((api) async {
    await api.confirmTelegramBot(
      body: TelegramBotConfirmation(code: _code.text.trim()),
    );
    if (mounted) {
      _code.clear();
      _link = null;
    }
  });

  Future<void> _disconnect() => _perform((api) async {
    await api.deleteTelegramBot();
    if (mounted) {
      _code.clear();
      _link = null;
    }
  });

  Future<void> _openTelegram(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } on Object {
      // The user can retry opening the same link.
    }
    if (mounted) setState(() => _error = context.l10n.telegramBotOpenFailed);
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(telegramBotStatusProvider(widget.userId)).value;
    if (status == null || (!status.enabled && !status.linked)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final link = _link;
    final canConnect = status.enabled && status.consentAllowed;
    final description = switch (status) {
      _ when status.linked && canConnect => l10n.telegramBotConnected,
      _ when status.linked => l10n.telegramBotPaused,
      _ when canConnect => l10n.telegramBotDisconnected,
      _ => l10n.telegramBotConsentRequired,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.send_outlined),
          title: Text(l10n.telegramBotTitle),
          subtitle: Text(_error ?? description),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  if (status.linked)
                    TextButton(
                      onPressed: _busy ? null : _disconnect,
                      child: Text(l10n.telegramBotDisconnect),
                    )
                  else if (canConnect)
                    TextButton(
                      onPressed: _busy ? null : _createLink,
                      child: Text(
                        link == null
                            ? l10n.telegramBotConnect
                            : l10n.telegramBotNewLink,
                      ),
                    ),
                  if (!status.consentAllowed && status.enabled)
                    TextButton(
                      onPressed: () => context.push(AppRoutes.consents),
                      child: Text(l10n.telegramBotConsentSettings),
                    ),
                  if (link != null && canConnect && !status.linked) ...[
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => unawaited(_openTelegram(link)),
                      child: Text(l10n.telegramBotOpen),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _refresh,
                      child: Text(l10n.telegramBotRefresh),
                    ),
                  ],
                ],
              ),
              if (canConnect &&
                  !status.linked &&
                  (link != null || status.confirmationPending)) ...[
                TextField(
                  controller: _code,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: l10n.telegramBotCode),
                ),
                TextButton(
                  onPressed: _busy || _code.text.trim().isEmpty
                      ? null
                      : _confirm,
                  child: Text(l10n.telegramBotConfirm),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

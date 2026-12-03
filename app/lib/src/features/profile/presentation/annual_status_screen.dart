import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../account_emails/application/account_emails.dart';
import '../../account_emails/presentation/account_email_failure.dart';
import '../../auth/application/sign_in_flow.dart';
import '../application/my_profile.dart';

class AnnualStatusBanner extends StatelessWidget {
  const AnnualStatusBanner({required this.confirmation, super.key});

  final AnnualStatusConfirmation confirmation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lastDay = tz.TZDateTime.from(
      confirmation.deadline.subtract(const Duration(microseconds: 1)),
      cityLocation(confirmation.timezone),
    );
    return Padding(
      padding: const EdgeInsets.all(CampusSpace.sm),
      child: InlineNotice(
        message: l10n.annualStatusDeadline(
          DateFormat.yMMMMd(l10n.localeName).format(lastDay),
        ),
        action: TextButton(
          key: const Key('annual-status-open'),
          onPressed: () => context.push(AppRoutes.annualStatus),
          child: Text(l10n.annualStatusTitle),
        ),
      ),
    );
  }
}

class AnnualStatusScreen extends ConsumerStatefulWidget {
  const AnnualStatusScreen({super.key});

  @override
  ConsumerState<AnnualStatusScreen> createState() => _AnnualStatusScreenState();
}

class _AnnualStatusScreenState extends ConsumerState<AnnualStatusScreen> {
  final _code = TextEditingController();
  String? _sentTo;
  bool _busy = false;
  bool _confirmed = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = accountEmailFailureMessage(context.l10n, error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(String email) => _run(() async {
    await ref
        .read(campusApiProvider)
        .accountEmails
        .requestAnnualStatusCode(body: EmailInput(email: email));
    if (!mounted) return;
    setState(() {
      _sentTo = email;
      _code.clear();
    });
  });

  Future<void> _confirm(String email) => _run(() async {
    if (!_confirmed) {
      if (_code.text.length != signInCodeLength) {
        setState(() => _error = context.l10n.signInCodeIncomplete);
        return;
      }
      await ref
          .read(campusApiProvider)
          .accountEmails
          .confirmAnnualStatus(
            body: StatusCodeInput(email: email, code: _code.text),
          );
      if (!mounted) return;
      setState(() => _confirmed = true);
    }
    ref.invalidate(myProfileProvider);
    await ref.read(myProfileProvider.future);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.annualStatusConfirmed)));
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.profile);
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final addresses = ref.watch(accountEmailsProvider);
    final sentTo = _sentTo;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.annualStatusTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: CampusGeometry.readingWidth,
            ),
            child: ListView(
              padding: CampusSpace.page,
              children: [
                Text(l10n.annualStatusExplanation),
                const SizedBox(height: CampusSpace.md),
                if (_error case final error?) ...[
                  InlineNotice(message: error, tone: NoticeTone.error),
                  const SizedBox(height: CampusSpace.sm),
                ],
                if (sentTo == null)
                  ..._addressChoices(addresses)
                else ...[
                  Text(l10n.emailsCodeSent(sentTo)),
                  const SizedBox(height: CampusSpace.sm),
                  TextField(
                    key: const Key('annual-status-code'),
                    controller: _code,
                    enabled: !_busy && !_confirmed,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(signInCodeLength),
                    ],
                    decoration: InputDecoration(
                      labelText: l10n.signInCodeLabel,
                    ),
                    onSubmitted: (_) => _confirm(sentTo),
                  ),
                  const SizedBox(height: CampusSpace.md),
                  BusyAction(
                    key: const Key('annual-status-confirm'),
                    onPressed: () => _confirm(sentTo),
                    busy: _busy,
                    label: _confirmed ? l10n.errorRetry : l10n.emailsConfirm,
                  ),
                  if (!_confirmed) ...[
                    TextButton(
                      onPressed: _busy ? null : () => _send(sentTo),
                      child: Text(l10n.emailsGetCode),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _sentTo = null;
                              _error = null;
                            }),
                      child: Text(l10n.signInChangeEmail),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _addressChoices(AsyncValue<List<AddressOutput>> addresses) {
    final l10n = context.l10n;
    final corporate = addresses.value
        ?.where((address) => address.kind == AddressOutputKind.corporate)
        .toList();
    return switch (corporate) {
      [] => [
        Text(l10n.annualStatusNoAddresses),
        TextButton(
          onPressed: () => context.push(AppRoutes.profileEmails),
          child: Text(l10n.profileEmails),
        ),
      ],
      final choices? => [
        Text(l10n.annualStatusChooseAddress),
        for (final address in choices)
          ListTile(
            title: Text(address.email),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy,
            onTap: () => _send(address.email),
          ),
        if (_busy) const LinearProgressIndicator(),
      ],
      _ when addresses.error != null => [
        ApiErrorView(
          error: addresses.error!,
          onRetry: () => ref.invalidate(accountEmailsProvider),
        ),
      ],
      _ => [const Center(child: CircularProgressIndicator())],
    };
  }
}

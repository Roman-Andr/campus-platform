import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/auth/auth_config.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/telegram/telegram_mini_app.dart';
import '../application/sign_in_flow.dart';
import 'auth_failure_message.dart';
import 'telegram_link_choice.dart';

/// Second step of signing in: the code from the e-mail, with a timer
/// before the code can be sent again.
class SignInCodeScreen extends ConsumerStatefulWidget {
  const SignInCodeScreen({super.key});

  @override
  ConsumerState<SignInCodeScreen> createState() => _SignInCodeScreenState();
}

class _SignInCodeScreenState extends ConsumerState<SignInCodeScreen> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  Timer? _timer;
  var _resendIn = Duration.zero;
  var _busy = false;
  var _resent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // The code was just sent.
    _startTimer(ref.read(authConfigProvider).resendDelay);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  String get _email => ref.read(signInFlowProvider).email!;

  void _startTimer(Duration wait) {
    _timer?.cancel();
    setState(() => _resendIn = wait);
    if (wait <= Duration.zero) return;
    final deadline = clock.now().add(wait);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final left = deadline.difference(clock.now());
      setState(() => _resendIn = left > Duration.zero ? left : Duration.zero);
      if (_resendIn == Duration.zero) timer.cancel();
    });
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final code = _code.text;
    setState(() {
      _busy = true;
      _error = null;
      _resent = false;
    });
    try {
      await ref
          .read(authServiceProvider)
          .signIn(
            email: _email,
            code: code,
            linkTelegram: ref.read(signInFlowProvider).linkTelegram,
          );
      // The router leaves the sign-in screens once the session starts.
      ref.read(signInFlowProvider.notifier).reset();
    } on Object catch (error) {
      if (!mounted) return;
      if (isRegistrationRequired(error)) {
        ref.read(signInFlowProvider.notifier).namesRequired(code);
        context.go(AppRoutes.signInName);
        return;
      }
      setState(() => _error = authFailureMessage(context.l10n, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    final before = _code.value;
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _busy || _code.value != before) return;
    final digits = clipboard?.text?.trim().replaceAll(RegExp(r'[\s-]'), '');
    if (digits == null ||
        digits.length != signInCodeLength ||
        !RegExp(r'^\d+$').hasMatch(digits)) {
      setState(() => _error = context.l10n.signInCodeIncomplete);
      return;
    }
    _code.text = digits;
    await _submit();
  }

  Future<void> _resend() async {
    if (_busy || _resendIn > Duration.zero) return;
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
      _resent = false;
    });
    try {
      await ref.read(authServiceProvider).requestCode(_email);
      if (!mounted) return;
      _code.clear();
      _startTimer(ref.read(authConfigProvider).resendDelay);
      setState(() => _resent = true);
    } on Object catch (error) {
      if (!mounted) return;
      if (ApiFailure.from(error) case ProblemFailure(:final retryAfter?)) {
        _startTimer(retryAfter);
      }
      setState(() => _error = authFailureMessage(l10n, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final email = ref.watch(signInFlowProvider).email ?? '';
    return FlowScaffold(
      scrollKey: const Key('auth-scroll'),
      title: l10n.signInCodeTitle,
      leading: BackButton(onPressed: () => context.go(AppRoutes.signIn)),
      footer: [
        BusyAction(
          key: const Key('sign-in-submit'),
          busy: _busy,
          onPressed: _submit,
          label: l10n.signInSubmit,
        ),
        if (_resendIn > Duration.zero)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CampusSpace.md),
            child: Text(
              l10n.signInResendIn(_countdown(_resendIn)),
              textAlign: TextAlign.center,
            ),
          )
        else
          TextButton(
            key: const Key('sign-in-resend'),
            onPressed: _busy ? null : _resend,
            child: Text(l10n.signInResend),
          ),
      ],
      children: [
        FormSection(
          title: l10n.signInCodeDelivery,
          description: l10n.signInCodeSent(email),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _busy ? null : () => context.go(AppRoutes.signIn),
              child: Text(l10n.signInChangeEmail),
            ),
          ),
        ),
        Form(
          key: _form,
          child: TextFormField(
            key: const Key('sign-in-code'),
            controller: _code,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(signInCodeLength),
            ],
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: l10n.signInCodeLabel,
              prefixIcon: const Icon(Icons.lock_outline),
              errorMaxLines: 3,
            ),
            validator: (value) => (value ?? '').length == signInCodeLength
                ? null
                : l10n.signInCodeIncomplete,
            onChanged: (value) {
              if (value.length == signInCodeLength) unawaited(_submit());
            },
            onFieldSubmitted: (_) => _submit(),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('sign-in-paste'),
            onPressed: _busy ? null : _paste,
            icon: const Icon(Icons.content_paste),
            label: Text(l10n.signInPasteCode),
          ),
        ),
        if (ref.watch(telegramLinkOfferProvider))
          TelegramLinkChoice(busy: _busy),
        if (_error case final error?)
          InlineNotice(
            key: const Key('auth-error'),
            message: error,
            tone: NoticeTone.error,
          )
        else if (_resent)
          InlineNotice(message: l10n.signInResent, tone: NoticeTone.success),
      ],
    );
  }

  /// `m:ss`, as on a timer.
  static String _countdown(Duration left) {
    final seconds = (left.inMilliseconds + 999) ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

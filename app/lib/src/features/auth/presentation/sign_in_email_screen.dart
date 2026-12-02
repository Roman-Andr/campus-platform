import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/theme/campus_colors.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../consents/presentation/consent_documents.dart';
import '../application/sign_in_flow.dart';
import 'auth_failure_message.dart';

/// Requests a sign-in code for a university or linked backup address.
class SignInEmailScreen extends ConsumerStatefulWidget {
  const SignInEmailScreen({super.key});

  @override
  ConsumerState<SignInEmailScreen> createState() => _SignInEmailScreenState();
}

class _SignInEmailScreenState extends ConsumerState<SignInEmailScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(
    text: ref.read(signInFlowProvider).email,
  );
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final email = normalizeEmail(_email.text);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authServiceProvider).requestCode(email);
      if (!mounted) return;
      ref.read(signInFlowProvider.notifier).codeSent(email);
      context.go(AppRoutes.signInCode);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = authFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
        ? AppBar()
        : null,
    body: SafeArea(child: LayoutBuilder(builder: _layout)),
  );

  Widget _layout(BuildContext context, BoxConstraints viewport) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final buttonStyle = theme.filledButtonTheme.style?.copyWith(
      minimumSize: const WidgetStatePropertyAll(
        Size(CampusGeometry.target, CampusGeometry.target + CampusSpace.sm),
      ),
      textStyle: WidgetStatePropertyAll(
        theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
    return SingleChildScrollView(
      key: const Key('auth-scroll'),
      padding: const EdgeInsets.symmetric(
        horizontal: CampusSpace.md,
        vertical: CampusSpace.lg,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 432,
            minHeight: math.max(0, viewport.maxHeight - CampusSpace.lg * 2),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SignInBrand(),
              const SizedBox(height: CampusSpace.xl),
              const _SignInAccessCard(),
              const SizedBox(height: CampusSpace.lg),
              _emailForm(context),
              if (_error case final error?) ...[
                const SizedBox(height: CampusSpace.sm),
                InlineNotice(
                  key: const Key('auth-error'),
                  message: error,
                  tone: NoticeTone.error,
                ),
              ],
              const SizedBox(height: CampusSpace.lg),
              FilledButtonTheme(
                data: FilledButtonThemeData(style: buttonStyle),
                child: BusyAction(
                  key: const Key('sign-in-get-code'),
                  busy: _busy,
                  onPressed: _submit,
                  label: l10n.signInGetCode,
                ),
              ),
              const SizedBox(height: CampusSpace.xs),
              Align(
                child: TextButton.icon(
                  onPressed: _busy ? null : _showDocuments,
                  icon: const Icon(Icons.description_outlined),
                  label: Text(
                    l10n.consentDocuments,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emailForm(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Text(
              l10n.signInEmailLabel,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: CampusSpace.sm),
          MergeSemantics(
            child: Semantics(
              label: l10n.signInEmailLabel,
              child: TextFormField(
                key: const Key('sign-in-email'),
                controller: _email,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: l10n.signInEmailHint,
                  prefixIcon: const Icon(Icons.mail_outline),
                  errorMaxLines: 3,
                ),
                validator: (value) => isEmail(normalizeEmail(value ?? ''))
                    ? null
                    : l10n.signInEmailInvalid,
                onFieldSubmitted: (_) => _submit(),
              ),
            ),
          ),
          const SizedBox(height: CampusSpace.sm),
          Text(
            l10n.signInEmailHelp,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  void _showDocuments() => showCampusDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.consentDocuments),
      scrollable: true,
      content: const ConsentDocuments(),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.consentClose),
        ),
      ],
    ),
  );
}

class _SignInBrand extends StatelessWidget {
  const _SignInBrand();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final text = theme.textTheme;
        final title = constraints.maxWidth < CampusGeometry.target * 7
            ? text.displaySmall
            : text.displayMedium?.copyWith(fontSize: 52, height: 1.12);
        return Column(
          children: [
            ExcludeSemantics(
              child: Container(
                width: CampusGeometry.target + CampusSpace.lg,
                height: CampusGeometry.target + CampusSpace.lg,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(
                    CampusGeometry.cardRadius,
                  ),
                ),
                child: Icon(
                  Icons.school_outlined,
                  size: CampusSpace.xl + CampusSpace.sm,
                  color: colors.onPrimary,
                ),
              ),
            ),
            const SizedBox(height: CampusSpace.sm),
            Semantics(
              header: true,
              child: Text(
                l10n.appTitle,
                style: title?.copyWith(fontWeight: FontWeight.w700),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: CampusSpace.sm),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: CampusSpace.md),
              child: Text(
                l10n.signInCommunityIntro,
                style: text.bodyLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 18,
                  height: 1.35,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SignInAccessCard extends StatelessWidget {
  const _SignInAccessCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      color: CampusColors.of(context).highlightSurface,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: CampusSpace.page,
        child: Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.account_balance_outlined,
                color: colors.onSurface,
                size: CampusGeometry.target,
              ),
            ),
            const SizedBox(width: CampusSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.signInAccessTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: CampusSpace.xs),
                  Text(
                    l10n.signInEmailIntro,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

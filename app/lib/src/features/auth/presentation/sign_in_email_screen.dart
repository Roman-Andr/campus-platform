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
    body: DecoratedBox(
      decoration: BoxDecoration(
        gradient: CampusColors.of(context).canvasGradient,
      ),
      child: SafeArea(child: LayoutBuilder(builder: _layout)),
    ),
  );

  Widget _layout(BuildContext context, BoxConstraints viewport) {
    final l10n = context.l10n;
    final colors = CampusColors.of(context);
    final comfortableHeight = viewport.maxHeight >= CampusGeometry.target * 12;
    final top = comfortableHeight
        ? CampusSpace.xl + CampusSpace.lg
        : CampusSpace.lg;
    return SingleChildScrollView(
      key: const Key('auth-scroll'),
      padding: EdgeInsets.fromLTRB(
        CampusSpace.md,
        top,
        CampusSpace.md,
        CampusSpace.lg,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 432,
            minHeight: math.max(0, viewport.maxHeight - top - CampusSpace.lg),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CampusBrandHeader(
                title: l10n.appTitle,
                description: l10n.signInCommunityIntro,
              ),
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
              BusyAction(
                key: const Key('sign-in-get-code'),
                busy: _busy,
                onPressed: _submit,
                label: l10n.signInGetCode,
                style: CampusButtonStyles.branded(context),
              ),
              const SizedBox(height: CampusSpace.xs),
              Align(
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.brandAccent,
                    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontSize: CampusSpace.md,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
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
    final colors = CampusColors.of(context);
    const radius = BorderRadius.all(
      Radius.circular(CampusGeometry.largeControlRadius),
    );
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Text(
              l10n.signInEmailLabel,
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.ink,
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
                  fillColor: colors.tintedSurface,
                  enabledBorder: const OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(
                      color: colors.brandAccent,
                      width: CampusGeometry.focusWidth,
                    ),
                  ),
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
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.35,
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

class _SignInAccessCard extends StatelessWidget {
  const _SignInAccessCard();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = CampusColors.of(context);
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: CampusSpace.xs,
      children: [
        Text(
          l10n.signInAccessTitle,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: colors.ink,
          ),
        ),
        Text(
          l10n.signInEmailIntro,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return Card(
      color: colors.highlightSurface,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: CampusSpace.page,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final largeText =
                MediaQuery.textScalerOf(context).scale(CampusSpace.md) >
                CampusSpace.lg;
            return largeText && constraints.maxWidth < CampusGeometry.target * 7
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: CampusSpace.sm,
                    children: [const CampusUniversityIllustration(), copy],
                  )
                : Row(
                    spacing: CampusSpace.md,
                    children: [
                      const CampusUniversityIllustration(),
                      Expanded(child: copy),
                    ],
                  );
          },
        ),
      ),
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/client_update.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../account_restriction/application/account_restriction_check.dart';
import '../../auth/presentation/sign_out.dart';
import '../../data_exports/presentation/data_exports_screen.dart';
import '../../profile/application/my_profile.dart';
import '../../translation/application/translation.dart';
import '../application/consents.dart';
import 'consent_documents.dart';
import 'consent_history.dart';

class ConsentsScreen extends ConsumerStatefulWidget {
  const ConsentsScreen({this.requiredAcceptance = false, super.key});

  final bool requiredAcceptance;

  @override
  ConsumerState<ConsentsScreen> createState() => _ConsentsScreenState();
}

class _ConsentsScreenState extends ConsumerState<ConsentsScreen> {
  bool _accepted = false;
  bool _crossBorder = false;
  bool _busy = false;
  Object? _error;

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = error);
        // A newer version may have appeared while this screen was open.
        ref.invalidate(documentsProvider);
        setState(() {
          _accepted = false;
          _crossBorder = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _accept(List<DocumentOutput> documents) => _perform(() async {
    final api = ref.read(campusApiProvider).consents;
    await api.acceptDocuments(
      body: AcceptanceInput(documentIds: requiredDocumentIds(documents)),
    );
    if (!mounted) return;
    final crossBorder = crossBorderDocument(documents);
    if (_crossBorder && crossBorder != null) {
      await api.changeCrossBorderConsent(
        body: CrossBorderInput(documentId: crossBorder.id, accepted: true),
      );
    }
    if (!mounted) return;
    ref.invalidate(myProfileProvider);
    ref.read(consentGateProvider.notifier).finish(accepted: true);
    ref.invalidate(consentHistoryProvider);
    ref.invalidate(translationAvailableProvider);
  });

  Future<void> _change(DocumentOutput document, bool accepted) async {
    if (!accepted) {
      final confirmed = await showCampusDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.consentRevokeTitle),
          scrollable: true,
          content: Text(context.l10n.consentRevokeEffects),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.consentCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.consentRevoke),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _perform(() async {
      await ref
          .read(campusApiProvider)
          .consents
          .changeCrossBorderConsent(
            body: CrossBorderInput(documentId: document.id, accepted: accepted),
          );
      if (!mounted) return;
      ref.invalidate(myProfileProvider);
      ref.invalidate(consentStatusProvider);
      ref.invalidate(consentHistoryProvider);
      ref.invalidate(translationAvailableProvider);
      await ref.read(consentStatusProvider.future);
    });
  }

  @override
  Widget build(BuildContext context) {
    final documents = ref.watch(documentsProvider).asData?.value;
    final crossBorder = documents == null
        ? null
        : crossBorderDocument(documents);
    final status = widget.requiredAcceptance
        ? const AsyncData(false)
        : ref.watch(consentStatusProvider);
    final l10n = context.l10n;
    final canAccept =
        documents != null && requiredDocumentIds(documents).isNotEmpty;
    return FlowScaffold(
      title: widget.requiredAcceptance
          ? l10n.consentUpdateTitle
          : l10n.consentDocuments,
      titleStyle:
          !widget.requiredAcceptance &&
              MediaQuery.textScalerOf(context).scale(CampusSpace.md) >
                  CampusSpace.lg
          ? Theme.of(context).textTheme.titleLarge
          : null,
      automaticallyImplyLeading: !widget.requiredAcceptance,
      footer: [
        if (widget.requiredAcceptance) ...[
          BusyAction(
            key: const Key('consent-accept'),
            busy: _busy,
            onPressed: _accepted && canAccept ? () => _accept(documents) : null,
            label: l10n.consentContinue,
          ),
          TextButton(
            onPressed: () async {
              final gate = ref.read(consentGateProvider.notifier);
              if (await signOut(context, ref.read(authServiceProvider))) {
                gate.finish(accepted: false);
              }
            },
            child: Text(l10n.signOut),
          ),
        ],
      ],
      children: [
        if (widget.requiredAcceptance) ...[
          Text(l10n.consentUpdateIntro),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const DataExportsScreen(),
              ),
            ),
            icon: const Icon(Icons.archive_outlined),
            label: Text(l10n.dataExportTitle),
          ),
        ],
        FormSection(
          title: l10n.consentCurrentDocuments,
          child: const ConsentDocuments(),
        ),
        if (widget.requiredAcceptance)
          ConsentCheckboxes(
            requiredAccepted: _accepted,
            crossBorderAccepted: _crossBorder,
            showCrossBorder: crossBorder != null,
            onRequiredChanged: _busy || !canAccept
                ? null
                : (value) => setState(() => _accepted = value),
            onCrossBorderChanged: _busy || !canAccept
                ? null
                : (value) => setState(() => _crossBorder = value),
          )
        else if (crossBorder != null)
          FormSection(
            title: l10n.consentOptionalTitle,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_busy || status.isLoading) const LinearProgressIndicator(),
                if (status.error case final error?)
                  InlineNotice(
                    message: apiFailureMessage(l10n, error),
                    tone: NoticeTone.error,
                    action: TextButton(
                      onPressed: () => ref.invalidate(consentStatusProvider),
                      child: Text(l10n.errorRetry),
                    ),
                  ),
                SwitchListTile(
                  key: const Key('consent-transfer-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.consentCrossBorder),
                  subtitle: Text(l10n.consentCrossBorderEffects),
                  value: status.value ?? false,
                  onChanged: _busy || status.asData == null
                      ? null
                      : (value) => _change(crossBorder, value),
                ),
              ],
            ),
          ),
        if (_error case final error?)
          InlineNotice(
            message: apiFailureMessage(l10n, error),
            tone: NoticeTone.error,
          ),
        if (!widget.requiredAcceptance) const ConsentHistorySection(),
      ],
    );
  }
}

/// Keeps the underlying screen and pending operation alive, hiding all its
/// controls until acceptance. A separate navigator contains document dialogs.
class ConsentGuard extends ConsumerWidget {
  const ConsentGuard({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(authStatusProvider, (_, next) {
      if (next.value == AuthenticationStatus.unauthenticated) {
        ref.read(consentGateProvider.notifier).finish(accepted: false);
      }
    });
    ref.listen(accountRestrictionProvider.select((value) => value != null), (
      _,
      blocked,
    ) {
      if (blocked) {
        ref.read(consentGateProvider.notifier).finish(accepted: false);
      }
    });
    final verification = accountRestrictionCheckProvider.select(
      (status) => status.requiresVerification,
    );
    ref.listen(verification, (_, checking) {
      if (checking) {
        ref.read(consentGateProvider.notifier).finish(accepted: false);
      }
    });
    final required =
        ref.watch(consentGateProvider) &&
        !ref.watch(verification) &&
        ref.watch(accountRestrictionProvider) == null &&
        ref.watch(clientUpdateRequiredProvider) == null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: required,
          child: ExcludeFocus(excluding: required, child: child),
        ),
        if (required) const Positioned.fill(child: _ConsentOverlay()),
      ],
    );
  }
}

class _ConsentOverlay extends ConsumerStatefulWidget {
  const _ConsentOverlay();

  @override
  ConsumerState<_ConsentOverlay> createState() => _ConsentOverlayState();
}

class _ConsentOverlayState extends ConsumerState<_ConsentOverlay> {
  final _navigator = GlobalKey<NavigatorState>();
  late final ChildBackButtonDispatcher _back;

  @override
  void initState() {
    super.initState();
    _back = ref
        .read(appRouterProvider)
        .backButtonDispatcher
        .createChildBackButtonDispatcher();
    _back.addCallback(_pop);
    _back.takePriority();
  }

  Future<bool> _pop() async {
    await _navigator.currentState?.maybePop();
    return true;
  }

  @override
  void dispose() {
    _back.removeCallback(_pop);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Navigator(
    key: _navigator,
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (_) => const PopScope(
        canPop: false,
        child: ConsentsScreen(requiredAcceptance: true),
      ),
    ),
  );
}

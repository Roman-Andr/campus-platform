import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/metadata.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../profile/application/my_profile.dart';
import '../../qr/presentation/meeting_qr_code.dart';
import '../application/affiliations.dart';
import '../domain/affiliation.dart';
import 'affiliation_labels.dart';

class AffiliationStatus extends StatelessWidget {
  const AffiliationStatus({required this.state, super.key});

  final AffiliationState? state;

  @override
  Widget build(BuildContext context) => StatusLabel(
    data: StatusViewData(
      label: affiliationStatusLabel(context.l10n, state),
      tone: state == AffiliationState.confirmed
          ? NoticeTone.success
          : NoticeTone.information,
    ),
  );
}

class AffiliationScreen extends ConsumerWidget {
  const AffiliationScreen({required this.kind, super.key});

  final AreaKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final user = profile.value;
    final city = user?.cityId;
    final directory = city == null
        ? null
        : ref.watch(
            kind == AreaKind.dormitory
                ? dormitoriesProvider(city)
                : facultiesProvider(city),
          );
    final area = user?.areaId(kind);
    final state = user?.affiliationState(kind);
    final name = directory?.value
        ?.where((place) => place.id == area)
        .firstOrNull
        ?.name;
    return Scaffold(
      appBar: AppBar(title: Text(affiliationAreaLabel(l, kind))),
      body: user == null
          ? profile.hasError
                ? ApiErrorView(
                    error: profile.error!,
                    onRetry: () => ref.invalidate(myProfileProvider),
                  )
                : const Center(child: CircularProgressIndicator())
          : ListView(
              padding: CampusSpace.page,
              children: [
                if (area == null)
                  StatePanel(
                    title: l.affiliationNoArea,
                    description: l.affiliationChooseArea,
                    icon: Icons.place_outlined,
                    action: FilledButton(
                      onPressed: () => context.push(AppRoutes.profileEdit),
                      child: Text(l.profileEditTitle),
                    ),
                  )
                else ...[
                  if (name != null) SectionHeading(title: name),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AffiliationStatus(state: state),
                  ),
                  const SizedBox(height: CampusSpace.md),
                  if (state == AffiliationState.revoked)
                    InlineNotice(message: l.affiliationAppealHint)
                  else if (state != AffiliationState.confirmed)
                    InlineNotice(message: l.affiliationMethods),
                  if (user.canShowAffiliationCode(kind))
                    Padding(
                      padding: const EdgeInsets.only(top: CampusSpace.md),
                      child: FilledButton.icon(
                        icon: const Icon(Icons.qr_code),
                        label: Text(
                          state == AffiliationState.confirmed
                              ? l.affiliationRenewalCode
                              : l.affiliationShowCode,
                        ),
                        onPressed: () async {
                          await context.push(AppRoutes.affiliationCodeOf(kind));
                          if (context.mounted) {
                            ref.invalidate(myProfileProvider);
                          }
                        },
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

class AffiliationCodeScreen extends ConsumerStatefulWidget {
  const AffiliationCodeScreen({required this.kind, super.key});

  final AreaKind kind;

  @override
  ConsumerState<AffiliationCodeScreen> createState() =>
      _AffiliationCodeScreenState();
}

class _AffiliationCodeScreenState extends ConsumerState<AffiliationCodeScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(affiliationQrProvider(widget.kind)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = affiliationQrProvider(widget.kind);
    final profile = ref.watch(myProfileProvider);
    final allowed = profile.value?.canShowAffiliationCode(widget.kind);
    return Scaffold(
      appBar: AppBar(title: Text(l.affiliationShowCode)),
      body: ListView(
        padding: CampusSpace.page,
        children: [
          if (allowed == null)
            if (profile.hasError)
              ApiErrorView(
                error: profile.error!,
                onRetry: () => ref.invalidate(myProfileProvider),
              )
            else
              const Center(child: CircularProgressIndicator())
          else if (!allowed)
            InlineNotice(message: l.affiliationStateChanged)
          else
            ref
                .watch(provider)
                .when(
                  skipLoadingOnRefresh: false,
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => InlineNotice(
                    message: affiliationFailureMessage(l, error),
                    tone: NoticeTone.error,
                    action: TextButton(
                      onPressed: () => ref.invalidate(provider),
                      child: Text(l.errorRetry),
                    ),
                  ),
                  data: (code) => Column(
                    children: [
                      Text(l.affiliationCodeInstructions),
                      const SizedBox(height: CampusSpace.md),
                      LayoutBuilder(
                        builder: (_, constraints) => MeetingQrCode(
                          document: code,
                          size: (constraints.maxWidth - CampusSpace.lg * 2)
                              .clamp(0.0, 300.0),
                          semanticsLabel: l.affiliationShowCode,
                        ),
                      ),
                    ],
                  ),
                ),
        ],
      ),
    );
  }
}

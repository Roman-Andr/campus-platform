import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../profile/application/my_profile.dart';
import '../../public_profile/application/public_profile.dart';
import '../../qr/presentation/qr_camera.dart';
import '../application/affiliations.dart';
import '../domain/affiliation.dart';
import 'affiliation_labels.dart';

class HeadmanScanScreen extends ConsumerStatefulWidget {
  const HeadmanScanScreen({super.key});

  @override
  ConsumerState<HeadmanScanScreen> createState() => _HeadmanScanScreenState();
}

class _HeadmanScanScreenState extends ConsumerState<HeadmanScanScreen> {
  final _keys = MutationKeys();
  AffiliationScanInput? _code;
  AffiliationCard? _card;
  String? _error;
  bool _busy = false;
  bool _confirmed = false;

  void _reset() => setState(() {
    _code = null;
    _card = null;
    _error = null;
    _confirmed = false;
  });

  Future<void> _scan(String raw) async {
    if (_busy || _error != null || _card != null) return;
    final code = scannedAffiliation(raw);
    if (code == null) {
      setState(() => _error = context.l10n.affiliationInvalidCode);
      return;
    }
    setState(() => _busy = true);
    try {
      final card = await ref
          .read(campusApiProvider)
          .affiliations
          .scanAffiliationCode(body: code);
      if (!mounted) return;
      setState(() {
        _code = code;
        _card = card;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = affiliationFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final code = _code;
    final card = _card;
    if (_busy || _confirmed || code == null || card == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(campusApiProvider)
          .affiliations
          .confirmAffiliationCode(
            body: code,
            options: Options(
              headers: {idempotencyKeyHeader: _keys.of(code.payload)},
            ),
          );
      if (!mounted) return;
      _keys.done(code.payload);
      ref.invalidate(headmanAffiliationsProvider(card.userId));
      ref.invalidate(affiliationMembersProvider);
      ref.invalidate(publicProfileProvider(card.userId));
      setState(() => _confirmed = true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = affiliationFailureMessage(context.l10n, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final profile = ref.watch(myProfileProvider);
    final viewer = profile.value;
    final card = _card;
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: Text(l.affiliationScan)),
      body: viewer == null
          ? profile.hasError
                ? ApiErrorView(
                    error: profile.error!,
                    onRetry: () => ref.invalidate(myProfileProvider),
                  )
                : const Center(child: CircularProgressIndicator())
          : !viewer.canVerifyAffiliations
          ? Padding(
              padding: CampusSpace.page,
              child: InlineNotice(message: l.affiliationWrongArea),
            )
          : ListView(
              padding: CampusSpace.page,
              children: [
                if (card == null && error == null)
                  if (_busy)
                    const Center(child: CircularProgressIndicator())
                  else ...[
                    Text(l.affiliationScanInstructions),
                    const SizedBox(height: CampusSpace.md),
                    AspectRatio(
                      aspectRatio: 1,
                      child: ref.watch(qrCameraBuilderProvider)(context, _scan),
                    ),
                  ],
                if (card != null) ...[
                  _Holder(card: card, cityId: viewer.cityId),
                  const SizedBox(height: CampusSpace.md),
                ],
                if (error != null)
                  InlineNotice(message: error, tone: NoticeTone.error),
                if (_confirmed) ...[
                  InlineNotice(
                    message: l.affiliationConfirmed,
                    tone: NoticeTone.success,
                  ),
                  TextButton(
                    onPressed: () =>
                        context.push(AppRoutes.userProfileOf(card!.userId)),
                    child: Text(l.publicProfileTitle),
                  ),
                ] else if (card != null) ...[
                  Text(l.affiliationCheckDocument),
                  const SizedBox(height: CampusSpace.sm),
                  FilledButton(
                    onPressed: _busy ? null : _confirm,
                    child: Text(l.affiliationConfirm),
                  ),
                ],
                if (card != null || error != null)
                  TextButton(
                    onPressed: _busy ? null : _reset,
                    child: Text(l.affiliationScanAgain),
                  ),
              ],
            ),
    );
  }
}

class _Holder extends ConsumerWidget {
  const _Holder({required this.card, required this.cityId});

  final AffiliationCard card;
  final String? cityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final name = '${card.firstName} ${card.lastName}';
    final photo = card.photo;
    final city = cityId;
    final directory = city == null
        ? null
        : ref.watch(
            card.kind == AreaKind.dormitory
                ? dormitoriesProvider(city)
                : facultiesProvider(city),
          );
    final area = directory?.value
        ?.where((item) => item.id == card.areaId)
        .firstOrNull
        ?.name;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ExcludeSemantics(
        child: CampusAvatar(
          label: name,
          image: photo is ProfilePhoto ? NetworkImage(photo.previewUrl) : null,
        ),
      ),
      title: Text(name),
      subtitle: Text(area ?? affiliationAreaLabel(l, card.kind)),
    );
  }
}

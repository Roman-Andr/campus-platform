import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../listings/application/listings.dart';
import '../../listings/domain/no_show.dart';
import '../application/disputes.dart';
import 'dispute_labels.dart';
import 'dispute_subject_card.dart';

Future<void> openDisputeForm(
  BuildContext context, {
  required ListingOutput listing,
  required String interactionId,
  required DisputeKind kind,
  required Future<void> Function() reloadSubject,
  DateTime? deadline,
}) async {
  final dispute = await Navigator.of(context).push<DisputeDetailOut>(
    MaterialPageRoute(
      builder: (_) => DisputeForm(
        listing: listing,
        interactionId: interactionId,
        kind: kind,
        deadline: deadline,
        reloadSubject: reloadSubject,
      ),
    ),
  );
  if (dispute != null && context.mounted) {
    unawaited(context.push(AppRoutes.disputeOf(dispute.id), extra: dispute));
  }
}

class DisputeForm extends ConsumerStatefulWidget {
  const DisputeForm({
    required this.listing,
    required this.interactionId,
    required this.kind,
    required this.reloadSubject,
    this.deadline,
    super.key,
  });

  final ListingOutput listing;
  final String interactionId;
  final DisputeKind kind;
  final Future<void> Function() reloadSubject;
  final DateTime? deadline;

  @override
  ConsumerState<DisputeForm> createState() => _DisputeFormState();
}

class _DisputeFormState extends ConsumerState<DisputeForm> {
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final _submission = DisputeSubmission(
    ref.read(campusApiProvider).disputes,
  );
  Object? _failure;
  bool _sending = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending || !_form.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _failure = null;
    });
    DisputeDetailOut? opened;
    try {
      opened = await _submission.send(
        DisputeOpenInput(
          listingId: widget.listing.id,
          interactionId: widget.interactionId,
          kind: widget.kind,
          reason: _reason.text.trim(),
        ),
      );
    } on Object catch (error) {
      if (mounted) setState(() => _failure = error);
    } finally {
      if (mounted) {
        ref.invalidate(
          interactionDisputesProvider((
            widget.listing.id,
            widget.interactionId,
          )),
        );
        if (opened != null) {
          refreshInteractionLists(ref);
          ref.invalidate(disputeProvider(opened.id));
        }
        unawaited(widget.reloadSubject());
        setState(() => _sending = false);
      }
    }
    if (opened != null && mounted) Navigator.of(context).pop(opened);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final cityTime = noShowCityTime(widget.listing, l);
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_sending,
      child: FlowScaffold(
        title: l.disputeOpen,
        pinFooter: true,
        titleInAppBar: true,
        contentPadding: CampusSpace.page,
        footer: [
          BusyAction(
            key: const Key('dispute-submit'),
            onPressed: _submit,
            busy: _sending,
            backgroundGradient: LinearGradient(
              colors: [
                Color.alphaBlend(
                  colors.onPrimary.withValues(alpha: 0.10),
                  colors.primary,
                ),
                colors.primary,
              ],
            ),
            label: l.disputeSubmit,
          ),
        ],
        children: [
          DisputeSubjectCard(
            listing: widget.listing,
            subject: disputeKindLabel(l, widget.kind),
          ),
          if (widget.deadline case final deadline?)
            Text(l.eventNoShowDisputeUntil(cityTime(deadline))),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeading(title: l.disputeReason),
              Form(
                key: _form,
                child: Semantics(
                  label: l.disputeReason,
                  child: TextFormField(
                    key: const Key('dispute-reason'),
                    controller: _reason,
                    readOnly: _sending,
                    minLines: 4,
                    maxLines: 8,
                    decoration: InputDecoration(hintText: l.disputeReasonHint),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? l.disputeReasonRequired
                        : null,
                  ),
                ),
              ),
            ],
          ),
          if (_failure case final error?)
            InlineNotice(
              message: disputeFailureMessage(l, error, cityTime: cityTime),
              tone: NoticeTone.error,
            ),
        ],
      ),
    );
  }
}

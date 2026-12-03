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
import '../../listings/application/listing_photo_draft.dart';
import '../../listings/application/listings.dart';
import '../../listings/domain/no_show.dart';
import '../../listings/presentation/listing_photos.dart';
import '../application/disputes.dart';
import 'dispute_labels.dart';
import 'dispute_subject_card.dart';

Future<void> openDisputeForm(
  BuildContext context, {
  required ListingOutput listing,
  String? interactionId,
  required DisputeKind kind,
  required Future<void> Function() reloadSubject,
  DateTime? deadline,
}) async {
  final dispute = await Navigator.of(context).push<(String, DisputeDetailOut?)>(
    MaterialPageRoute(
      builder: (_) => ProviderScope(
        overrides: [
          listingPhotoDraftProvider.overrideWith(_DisputePhotoDraft.new),
        ],
        child: _DisputeForm(
          listing: listing,
          interactionId: interactionId,
          kind: kind,
          deadline: deadline,
          reloadSubject: reloadSubject,
        ),
      ),
    ),
  );
  if (dispute != null && context.mounted) {
    unawaited(context.push(AppRoutes.disputeOf(dispute.$1), extra: dispute.$2));
  }
}

class _DisputePhotoDraft extends ListingPhotoDraft {
  @override
  int get limit => 10;
}

class _DisputeForm extends ConsumerStatefulWidget {
  const _DisputeForm({
    required this.listing,
    required this.interactionId,
    required this.kind,
    required this.reloadSubject,
    this.deadline,
  });

  final ListingOutput listing;
  final String? interactionId;
  final DisputeKind kind;
  final Future<void> Function() reloadSubject;
  final DateTime? deadline;

  @override
  ConsumerState<_DisputeForm> createState() => _DisputeFormState();
}

class _DisputeFormState extends ConsumerState<_DisputeForm> {
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final _submission = DisputeSubmission(
    ref.read(campusApiProvider).disputes,
  );
  Object? _failure;
  bool _sending = false;
  bool _picking = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending || _picking) return;
    final photos = ref.read(listingPhotoDraftProvider);
    if (photos.any((slot) => slot.phase != PhotoSlotPhase.ready) ||
        !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _sending = true;
      _failure = null;
    });
    (String, DisputeDetailOut?)? opened;
    final draft = ref.read(listingPhotoDraftProvider.notifier);
    final photoIds = draft.readyIds;
    final attachments = photoIds.isEmpty ? null : photoIds;
    final reason = _reason.text.trim();
    final listingId = widget.listing.id;
    final interactionId = widget.interactionId;

    try {
      if (interactionId == null) {
        final response = await _submission.sendEvent(
          ref.read(campusApiProvider).eventNoShows,
          listingId: listingId,
          input: EventDisputeOpenInput(
            reason: reason,
            attachmentFileIds: attachments,
          ),
        );
        if (response.dispute case final NoShowDisputeOutput dispute) {
          opened = (dispute.id, null);
        }
      } else {
        final detail = await _submission.send(
          DisputeOpenInput(
            listingId: listingId,
            interactionId: interactionId,
            kind: widget.kind,
            reason: reason,
            attachmentFileIds: attachments,
          ),
        );
        opened = (detail.id, detail);
      }
    } on Object catch (error) {
      if (mounted) setState(() => _failure = error);
    } finally {
      if (mounted) {
        if (interactionId != null) {
          ref.invalidate(
            interactionDisputesProvider((listingId, interactionId)),
          );
        }
        if (opened != null) {
          refreshInteractionLists(ref);
          ref.invalidate(disputeProvider(opened.$1));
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
    final photos = ref.watch(listingPhotoDraftProvider);
    final unfinished = photos.any((slot) => slot.phase != PhotoSlotPhase.ready);
    return PopScope(
      canPop: !_sending && !_picking,
      child: FlowScaffold(
        title: l.disputeOpen,
        pinFooter: true,
        titleInAppBar: true,
        contentPadding: CampusSpace.page,
        footer: [
          BusyAction(
            key: const Key('dispute-submit'),
            onPressed: _picking || unfinished ? null : _submit,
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
          FormSection(
            title: l.disputeAttachments,
            child: ListingPhotosField(
              enabled: !_sending,
              showListingActions: false,
              onPickingChanged: (picking) => setState(() => _picking = picking),
            ),
          ),
          if (unfinished) Text(l.disputeAttachmentsWait),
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

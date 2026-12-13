import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/listing_links.dart';
import '../../../core/time/city_time.dart';

class AssistantMeetingInvitationButton extends StatelessWidget {
  const AssistantMeetingInvitationButton(this.invitation, {super.key});

  final AssistantMeetingInvitation invitation;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _InvitationDialog(invitation),
      ),
    ),
    child: Text(context.l10n.assistantMeetingInvitation),
  );
}

class _InvitationDialog extends StatefulWidget {
  const _InvitationDialog(this.invitation);

  final AssistantMeetingInvitation invitation;

  @override
  State<_InvitationDialog> createState() => _InvitationDialogState();
}

class _InvitationDialogState extends State<_InvitationDialog> {
  TextEditingController? _draft;
  String? _feedback;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final invite = widget.invitation;
    final l = context.l10n;
    final room = Uri.parse(
      AppRoutes.resourceOf(invite.resourceId, at: invite.startsAt),
    );
    final link = Uri.https(
      ListingLinks.fromEnvironment().domain,
      room.path,
      room.queryParameters,
    );
    String local(DateTime time) => formatCityTime(
      time,
      timezone: invite.timezone,
      city: invite.timezone,
      l10n: l,
      includeDate: true,
      alwaysShowZone: true,
    );
    _draft ??= TextEditingController(
      text: l.assistantMeetingInvitationText(
        invite.resourceName,
        local(invite.startsAt),
        local(invite.endsAt),
        link.toString(),
      ),
    );
  }

  Future<void> _copy() async {
    final l = context.l10n;
    try {
      await Clipboard.setData(ClipboardData(text: _draft!.text));
      if (mounted) {
        setState(() => _feedback = l.assistantMeetingInvitationCopied);
      }
    } on Object {
      if (mounted) {
        setState(() => _feedback = l.assistantMeetingInvitationCopyFailed);
      }
    }
  }

  @override
  void dispose() {
    _draft?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.assistantMeetingInvitation),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _draft,
              decoration: InputDecoration(
                labelText: l.assistantMeetingInvitationDraft,
              ),
              minLines: 4,
              maxLines: 8,
              onChanged: (_) => setState(() => _feedback = null),
            ),
            if (_feedback case final text?)
              Semantics(liveRegion: true, child: Text(text)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.bookingBack),
        ),
        FilledButton(
          onPressed: _copy,
          child: Text(l.assistantMeetingInvitationCopy),
        ),
      ],
    );
  }
}

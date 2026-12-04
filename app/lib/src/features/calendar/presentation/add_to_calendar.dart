import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';

final calendarFileSaverProvider =
    Provider<Future<void> Function(String, Uint8List)>((ref) {
      return (name, bytes) async {
        await FileSaver.instance.saveAs(
          name: name,
          bytes: bytes,
          fileExtension: 'ics',
          mimeType: MimeType.custom,
          customMimeType: 'text/calendar',
        );
      };
    });

class AddToCalendar extends ConsumerStatefulWidget {
  const AddToCalendar({required this.listingId, this.interactionId, super.key});

  final String listingId;
  final String? interactionId;

  @override
  ConsumerState<AddToCalendar> createState() => _AddToCalendarState();
}

class _AddToCalendarState extends ConsumerState<AddToCalendar> {
  final _cancel = CancelToken();
  bool _busy = false;

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    setState(() => _busy = true);
    try {
      final api = ref.read(campusApiProvider).calendar;
      final interaction = widget.interactionId;
      final content = interaction == null
          ? await api.downloadCalendarEvent(
              listingId: widget.listingId,
              cancelToken: _cancel,
            )
          : await api.downloadCalendarLesson(
              listingId: widget.listingId,
              interactionId: interaction,
              cancelToken: _cancel,
            );
      if (!mounted) return;
      await ref.read(calendarFileSaverProvider)(
        interaction == null ? 'campus-event' : 'campus-lesson',
        utf8.encode(content),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(apiFailureMessage(context.l10n, error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: _busy ? null : _download,
    icon: const Icon(Icons.event_available_outlined),
    label: Text(context.l10n.calendarAdd),
  );
}

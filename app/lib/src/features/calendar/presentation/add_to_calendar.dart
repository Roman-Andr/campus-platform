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
  const AddToCalendar({
    required String listingId,
    this.interactionId,
    super.key,
  }) : _id = listingId,
       _isBooking = false;

  const AddToCalendar.booking({required String bookingId, super.key})
    : _id = bookingId,
      _isBooking = true,
      interactionId = null;

  final String _id;
  final bool _isBooking;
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
      final (name, download) = switch ((
        widget._isBooking,
        widget.interactionId,
      )) {
        (true, _) => (
          'campus-booking',
          api.downloadCalendarBooking(
            bookingId: widget._id,
            cancelToken: _cancel,
          ),
        ),
        (false, null) => (
          'campus-event',
          api.downloadCalendarEvent(
            listingId: widget._id,
            cancelToken: _cancel,
          ),
        ),
        (false, final String interaction) => (
          'campus-lesson',
          api.downloadCalendarLesson(
            listingId: widget._id,
            interactionId: interaction,
            cancelToken: _cancel,
          ),
        ),
      };
      final content = await download;
      if (!mounted) return;
      await ref.read(calendarFileSaverProvider)(name, utf8.encode(content));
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

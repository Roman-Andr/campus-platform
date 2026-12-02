import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/photos.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../application/chat_message_photos.dart';

/// Reserves the same layout while queued or waiting for signed links.
class PendingMessagePhotos extends StatelessWidget {
  const PendingMessagePhotos({required this.count, super.key});

  final int count;

  @override
  Widget build(BuildContext context) => PhotoStrip(
    children: List.filled(
      count,
      ClipRRect(
        borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
        child: const SizedBox.square(
          dimension: CampusGeometry.photoWidth,
          child: PhotoPlaceholder(),
        ),
      ),
    ),
  );
}

/// Signed photos of a delivered message.
///
/// Links expire quickly, so the widget requests a fresh set when the earliest
/// one is about to expire and offers an explicit retry when the request fails
/// (for example, the message was deleted on another device).
class DeliveredMessagePhotos extends ConsumerStatefulWidget {
  const DeliveredMessagePhotos({
    required this.chatId,
    required this.messageId,
    required this.count,
    super.key,
  });

  final String chatId;
  final String messageId;
  final int count;
  @override
  ConsumerState<DeliveredMessagePhotos> createState() =>
      _DeliveredMessagePhotosState();
}

class _DeliveredMessagePhotosState
    extends ConsumerState<DeliveredMessagePhotos> {
  Timer? _refresh;
  DateTime? _scheduledFor;

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  void _schedule(List<ChatPhotoOutput> photos) {
    if (photos.isEmpty) return;
    final expiresAt = photos
        .map((photo) => photo.expiresAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    if (_scheduledFor == expiresAt) return;
    _scheduledFor = expiresAt;
    _refresh?.cancel();
    final wait = expiresAt.difference(clock.now());
    _refresh = Timer(wait.isNegative ? const Duration(seconds: 1) : wait, () {
      if (!mounted) return;
      _scheduledFor = null;
      ref.invalidate(
        chatMessagePhotosProvider(widget.chatId, widget.messageId),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final photos = ref.watch(
      chatMessagePhotosProvider(widget.chatId, widget.messageId),
    );
    return switch (photos) {
      AsyncValue(value: final items?) when items.isNotEmpty => _grid(items),
      AsyncValue(hasValue: true) => const SizedBox.shrink(),
      AsyncValue(hasError: true) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(l10n.chatPhotosUnavailable)),
          IconButton(
            key: ValueKey('chat-photos-retry-${widget.messageId}'),
            tooltip: l10n.chatMessageRetry,
            onPressed: () => ref.invalidate(
              chatMessagePhotosProvider(widget.chatId, widget.messageId),
            ),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      _ => PendingMessagePhotos(count: widget.count),
    };
  }

  Widget _grid(List<ChatPhotoOutput> photos) {
    _schedule(photos);
    return PhotoStrip(
      children: [
        for (final (index, photo) in photos.indexed)
          SizedBox.square(
            dimension: CampusGeometry.photoWidth,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(CampusGeometry.controlRadius),
              child: CampusPhoto(
                url: photo.url,
                cacheKey: 'chat-photo:${photo.id}',
                semanticLabel: context.l10n.photoOf(index + 1, photos.length),
              ),
            ),
          ),
      ],
    );
  }
}

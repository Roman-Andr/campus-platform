import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../../../core/photos/photo_upload.dart';
import '../application/listing_photo_draft.dart';
import '../application/listings.dart';

const _galleryHeight = 260.0;
const _heroAspectRatio = 1.64;

String rejectionMessage(AppLocalizations l, String? reason, int maxMegabytes) =>
    switch (reason) {
      'invalid_size' => l.photoRejectedTooLarge(maxMegabytes),
      'unsupported_image' => l.photoRejectedUnsupported,
      'too_many_pixels' => l.photoRejectedTooManyPixels,
      'invalid_image' => l.photoRejectedInvalidImage,
      _ => l.photoRejectedOther,
    };

int megabytes(int bytes) => (bytes / (1024 * 1024)).ceil();

/// Binds the editor to its existing photo picker and upload pipeline.
class ListingPhotosField extends ConsumerStatefulWidget {
  const ListingPhotosField({
    required this.enabled,
    required this.onPickingChanged,
    this.showListingActions = true,
    this.deferUpload = false,
    super.key,
  });
  final bool enabled;
  final ValueChanged<bool> onPickingChanged;
  final bool showListingActions;
  final bool deferUpload;

  @override
  ConsumerState<ListingPhotosField> createState() => _ListingPhotosFieldState();
}

class _ListingPhotosFieldState extends ConsumerState<ListingPhotosField> {
  List<String> _notices = const [];
  bool _picking = false;

  Future<void> _add(Future<List<XFile>> Function(int room) pick) async {
    if (_picking || !widget.enabled) return;
    final draft = ref.read(listingPhotoDraftProvider.notifier);
    final l = context.l10n;
    final config = ref.read(photoConfigProvider);
    setState(() => _picking = true);
    widget.onPickingChanged(true);
    try {
      final files = await pick(draft.room);
      if (files.isEmpty || !mounted) return;
      final result = await draft.add(files, deferUpload: widget.deferUpload);
      if (!mounted) return;
      setState(
        () => _notices = [
          if (result.overLimit > 0) l.photoLimit(draft.limit),
          for (final name in result.tooLarge)
            l.photoTooLarge(name, megabytes(config.maxBytes)),
        ],
      );
    } catch (error) {
      if (mounted) setState(() => _notices = [apiFailureMessage(l, error)]);
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        widget.onPickingChanged(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final slots = ref.watch(listingPhotoDraftProvider);
    final draft = ref.read(listingPhotoDraftProvider.notifier);
    final config = ref.watch(photoConfigProvider);
    final picker = ref.watch(photoPickerProvider);
    final enabled = widget.enabled && !_picking;
    final canAdd = enabled && draft.room > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.photoCount(slots.length, draft.limit)),
        const SizedBox(height: CampusSpace.sm),
        Wrap(
          spacing: CampusSpace.sm,
          runSpacing: CampusSpace.xs,
          children: [
            OutlinedButton.icon(
              key: const Key('photo-gallery'),
              onPressed: canAdd
                  ? () => _add((room) => picker.gallery(limit: room))
                  : null,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(l.photoChoose),
            ),
            if (picker.hasCamera)
              OutlinedButton.icon(
                key: const Key('photo-camera'),
                onPressed: canAdd
                    ? () => _add((_) async => [?await picker.camera()])
                    : null,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(l.photoTake),
              ),
          ],
        ),
        for (final notice in _notices)
          Padding(
            padding: const EdgeInsets.only(top: CampusSpace.sm),
            child: InlineNotice(message: notice, tone: NoticeTone.error),
          ),
        if (slots.isNotEmpty) ...[
          const SizedBox(height: CampusSpace.sm),
          PhotoStrip(
            children: [
              for (final (index, slot) in slots.indexed)
                _SlotTile(
                  key: ValueKey(slot.key),
                  slot: slot,
                  index: index,
                  showListingActions: widget.showListingActions,
                  maxMegabytes: megabytes(config.maxBytes),
                  onRemove: enabled ? () => draft.remove(slot.key) : null,
                  onEarlier: enabled && widget.showListingActions && index > 0
                      ? () => draft.move(index, index - 1)
                      : null,
                  onLater:
                      enabled &&
                          widget.showListingActions &&
                          index < slots.length - 1
                      ? () => draft.move(index, index + 1)
                      : null,
                  onRetry: enabled && !widget.deferUpload
                      ? () => draft.retry(slot.key)
                      : null,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

Widget listingPhotoPreview(PhotoSlot slot) {
  if (slot.bytes case final bytes?) {
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) =>
          const PhotoPlaceholder(icon: Icons.broken_image_outlined),
    );
  }
  if (slot.previewUrl case final url?) {
    return CampusPhoto(url: url, cacheKey: 'preview:${slot.fileId}');
  }
  return const PhotoPlaceholder();
}

class _SlotTile extends StatelessWidget {
  const _SlotTile({
    required this.slot,
    required this.index,
    required this.showListingActions,
    required this.maxMegabytes,
    required this.onRemove,
    required this.onEarlier,
    required this.onLater,
    required this.onRetry,
    super.key,
  });
  final PhotoSlot slot;
  final int index;
  final bool showListingActions;
  final int maxMegabytes;
  final VoidCallback? onRemove;
  final VoidCallback? onEarlier;
  final VoidCallback? onLater;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final (stage, label) = switch (slot.phase) {
      PhotoSlotPhase.local => (PhotoStage.local, l.itemDraftLocalPhoto),
      PhotoSlotPhase.uploading => (
        PhotoStage.uploading,
        l.photoUploading((slot.progress * 100).round()),
      ),
      PhotoSlotPhase.processing => (PhotoStage.processing, l.photoProcessing),
      PhotoSlotPhase.ready => (
        PhotoStage.ready,
        showListingActions && index == 0
            ? l.itemEditorCover
            : l.itemEditorPhotoReady,
      ),
      PhotoSlotPhase.rejected => (
        PhotoStage.failed,
        l.photoRejected(
          rejectionMessage(l, slot.rejectionReason, maxMegabytes),
        ),
      ),
      PhotoSlotPhase.failed => (
        PhotoStage.failed,
        slot.error == null
            ? l.listingLocalPhotoRetry
            : apiFailureMessage(l, slot.error!),
      ),
    };
    return PhotoTile(
      key: Key('photo-slot-$index'),
      stage: stage,
      label: label,
      preview: stage == PhotoStage.failed ? null : listingPhotoPreview(slot),
      action: Wrap(
        children: [
          if (showListingActions && index > 0)
            IconButton(
              key: Key('photo-earlier-$index'),
              tooltip: l.photoMoveEarlier,
              onPressed: onEarlier,
              icon: const Icon(Icons.chevron_left),
            ),
          if (onLater != null)
            IconButton(
              tooltip: l.itemEditorPhotoLater,
              onPressed: onLater,
              icon: const Icon(Icons.chevron_right),
            ),
          if (slot.phase == PhotoSlotPhase.failed)
            IconButton(
              key: Key('photo-retry-$index'),
              tooltip: l.errorRetry,
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
            ),
          IconButton(
            key: Key('photo-remove-$index'),
            tooltip: l.photoRemove,
            onPressed: onRemove,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// Swipeable photos on the listing card; nothing when there are none.
class ListingGallery extends ConsumerStatefulWidget {
  const ListingGallery({required this.id, this.immersive = false, super.key});
  final String id;
  final bool immersive;
  @override
  ConsumerState<ListingGallery> createState() => _ListingGalleryState();
}

class _ListingGalleryState extends ConsumerState<ListingGallery> {
  final _pages = PageController();
  int page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _move(int direction, int length) {
    final next = (page + direction).clamp(0, length - 1);
    if (!_pages.hasClients || next == page) return;
    if (CampusMotion.reduced(context)) {
      _pages.jumpToPage(next);
    } else {
      unawaited(
        _pages.animateToPage(
          next,
          duration: CampusMotion.content,
          curve: CampusMotion.curve,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final photos = ref.watch(listingPhotosProvider(widget.id));
    return switch (photos) {
      AsyncValue(error: final error?)
          when widget.immersive && listingAccessLost(error) =>
        const SizedBox.shrink(),
      AsyncValue(value: final items?)
          when widget.immersive && items.isNotEmpty =>
        _heroGallery(context, l, items),
      AsyncValue(value: final items?) when items.isNotEmpty => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          children: [
            SizedBox(
              height: _galleryHeight,
              child: PageView(
                key: const Key('listing-gallery'),
                onPageChanged: (index) => setState(() => page = index),
                children: [
                  for (final (index, photo) in items.indexed)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CampusPhoto(
                        url: photo.url,
                        cacheKey: 'photo:${photo.id}',
                        fit: BoxFit.contain,
                        semanticLabel: l.photoOf(index + 1, items.length),
                      ),
                    ),
                ],
              ),
            ),
            if (items.length > 1)
              Text(
                l.photoOf(page.clamp(0, items.length - 1) + 1, items.length),
              ),
          ],
        ),
      ),
      AsyncValue(isLoading: true, hasValue: false) when widget.immersive =>
        ClipRRect(
          borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
          child: const AspectRatio(
            aspectRatio: _heroAspectRatio,
            child: PhotoPlaceholder(),
          ),
        ),
      AsyncValue(isLoading: true, hasValue: false) => const SizedBox(
        height: _galleryHeight,
        child: PhotoPlaceholder(),
      ),
      AsyncError(:final error) => Row(
        children: [
          Expanded(child: Text(apiFailureMessage(l, error))),
          TextButton(
            onPressed: () => ref.invalidate(listingPhotosProvider(widget.id)),
            child: Text(l.errorRetry),
          ),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }

  void _openPhoto(BuildContext context, String photoId, String label) {
    final listingId = widget.id;
    unawaited(
      showCampusSheet<void>(
        context: context,
        builder: (context) => Consumer(
          builder: (context, ref, _) {
            final listing = ref.watch(listingProvider(listingId));
            final photos = ref.watch(listingPhotosProvider(listingId));
            final photo = photos.value
                ?.where((photo) => photo.id == photoId)
                .firstOrNull;
            if (listingAccessLost(listing.error) ||
                listingAccessLost(photos.error) ||
                photo == null) {
              return Padding(
                padding: CampusSpace.section,
                child: Text(context.l10n.listingUnavailable),
              );
            }
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.65,
              child: InteractiveViewer(
                child: CampusPhoto(
                  url: photo.url,
                  cacheKey: 'photo:${photo.id}',
                  fit: BoxFit.contain,
                  semanticLabel: label,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _heroGallery(
    BuildContext context,
    AppLocalizations l,
    List<PhotoOutput> items,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    return ClipRRect(
      borderRadius: BorderRadius.circular(CampusGeometry.cardRadius),
      child: AspectRatio(
        aspectRatio: _heroAspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                    _move(-direction, items.length),
                const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                    _move(direction, items.length),
              },
              child: PageView.builder(
                key: const Key('listing-gallery'),
                controller: _pages,
                itemCount: items.length,
                onPageChanged: (index) => setState(() => page = index),
                itemBuilder: (context, index) {
                  final photo = items[index];
                  final label = l.photoOf(index + 1, items.length);
                  return Semantics(
                    label: label,
                    hint: l.itemOpenPhoto,
                    button: true,
                    child: InkWell(
                      onTap: () => _openPhoto(context, photo.id, label),
                      child: ExcludeSemantics(
                        child: CampusPhoto(
                          url: photo.url,
                          cacheKey: 'photo:${photo.id}',
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (items.length > 1)
              PositionedDirectional(
                end: CampusSpace.sm,
                bottom: CampusSpace.sm,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.inverseSurface,
                        borderRadius: BorderRadius.circular(
                          CampusGeometry.controlRadius,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: CampusSpace.sm,
                          vertical: CampusSpace.xs,
                        ),
                        child: Text(
                          '${page.clamp(0, items.length - 1) + 1} / ${items.length}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onInverseSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The first photo's preview carried by a listing row; a plain icon without
/// photos. The link comes with the row, so a feed page needs no photo request.
class ListingThumbnail extends StatelessWidget {
  const ListingThumbnail({required this.listing, super.key});
  final ListingOutput listing;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 56,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ListingPreview(
        listing: listing,
        imageKey: Key('listing-thumbnail-${listing.id}'),
      ),
    ),
  );
}

class ListingPreview extends StatelessWidget {
  const ListingPreview({
    required this.listing,
    this.imageKey,
    this.fallback,
    super.key,
  });

  final ListingOutput listing;
  final Key? imageKey;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    final url = listing.previewUrl;
    if (url == null || url.isEmpty) {
      return fallback ?? const PhotoPlaceholder();
    }
    return CampusPhoto(
      key: imageKey,
      url: url,
      cacheKey: 'preview:${listing.previewFileId ?? listing.id}',
      semanticLabel: context.l10n.photoPreview,
      fallback: fallback,
    );
  }
}

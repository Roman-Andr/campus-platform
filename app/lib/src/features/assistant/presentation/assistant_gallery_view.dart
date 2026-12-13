import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../../listings/application/listings.dart';

/// Display the exact snapshot. Never substitute a changed live gallery.
class AssistantGalleryView extends ConsumerWidget {
  const AssistantGalleryView({
    required this.listingId,
    required this.preview,
    this.session,
    this.onSelect,
    this.onConfirm,
    super.key,
  });

  final String listingId;
  final AssistantGalleryPreview preview;
  final CancelToken? session;
  final ValueChanged<List<String>>? onSelect;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gallery = ref.watch(listingPhotosProvider(listingId));
    // Keep the picker mounted while signed links for this snapshot renew.
    final photos = gallery.hasError ? null : gallery.value;
    if (photos == null && gallery.isLoading) {
      return const LinearProgressIndicator();
    }
    if (photos == null ||
        !listEquals(preview.before, photos.map((p) => p.id).toList())) {
      return Text(context.l10n.assistantGalleryUnavailable);
    }
    final factory = ref.watch(photoImageProvider);
    return _GalleryPreview(
      key: ValueKey((listingId, Object.hashAll(preview.before))),
      urls: [for (final photo in photos) photo.previewUrl],
      assets: {
        for (final photo in photos)
          photo.id: factory(photo.previewUrl, cacheKey: 'preview:${photo.id}'),
      },
      preview: preview,
      session: session,
      onSelect: onSelect,
      onConfirm: onConfirm,
    );
  }
}

class _GalleryPreview extends StatefulWidget {
  const _GalleryPreview({
    required this.assets,
    required this.urls,
    required this.preview,
    this.session,
    this.onSelect,
    this.onConfirm,
    super.key,
  });

  final List<String> urls;
  final Map<String, ImageProvider> assets;
  final AssistantGalleryPreview preview;
  final CancelToken? session;
  final ValueChanged<List<String>>? onSelect;
  final VoidCallback? onConfirm;

  @override
  State<_GalleryPreview> createState() => _GalleryPreviewState();
}

class _GalleryPreviewState extends State<_GalleryPreview> {
  Future<bool>? _images;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _images ??= _load();
  }

  @override
  void didUpdateWidget(_GalleryPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.urls, widget.urls)) _images = _load();
  }

  Future<bool> _load() async {
    var failed = false;
    await Future.wait(
      widget.assets.values.map(
        (image) =>
            precacheImage(image, context, onError: (_, _) => failed = true),
      ),
    );
    return !failed;
  }

  Future<void> _choose() async {
    final session = widget.session;
    if (session?.isCancelled == true) return;
    final before = widget.preview.before;
    final assets = widget.assets;
    final onSelect = widget.onSelect;
    final order = await showCampusDialog<List<String>>(
      context: context,
      builder: (_) => FutureBuilder(
        future: session?.whenCancel,
        builder: (context, _) {
          if (session?.isCancelled != true) {
            return _GallerySelection(before: before, assets: assets);
          }
          final route = ModalRoute.of(context);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (route != null && route.isActive) {
              route.navigator?.removeRoute(route);
            }
          });
          return const SizedBox.shrink();
        },
      ),
    );
    if (mounted && session?.isCancelled != true && order != null) {
      onSelect?.call(order);
    }
  }

  Widget _strip(String label, List<String> order) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: CampusSpace.xs,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      if (order.isEmpty) Text(context.l10n.assistantGalleryEmpty),
      Wrap(
        spacing: CampusSpace.xs,
        children: [
          for (final (index, id) in order.indexed)
            _thumbnail(context, widget.assets[id]!, index, order.length),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final after = widget.preview.after;
    return FutureBuilder<bool>(
      future: _images,
      builder: (context, images) {
        if (images.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (images.data != true) return Text(l.assistantGalleryUnavailable);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: CampusSpace.xs,
          children: [
            _strip(l.assistantGalleryBefore, widget.preview.before),
            if (after == null)
              OutlinedButton(
                onPressed: widget.onSelect == null ? null : _choose,
                child: Text(l.assistantGalleryChoose),
              )
            else ...[
              _strip(l.assistantGalleryAfter, after),
              FilledButton(
                onPressed: widget.onConfirm,
                child: Text(l.assistantGalleryApply),
              ),
            ],
          ],
        );
      },
    );
  }
}

Widget _thumbnail(
  BuildContext context,
  ImageProvider image,
  int index,
  int count,
) {
  final label = index == 0
      ? context.l10n.assistantGalleryCover
      : context.l10n.photoOf(index + 1, count);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox.square(
        dimension: 64,
        child: Image(image: image, semanticLabel: label, fit: BoxFit.cover),
      ),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _GallerySelection extends StatefulWidget {
  const _GallerySelection({required this.before, required this.assets});

  final List<String> before;
  final Map<String, ImageProvider> assets;

  @override
  State<_GallerySelection> createState() => _GallerySelectionState();
}

class _GallerySelectionState extends State<_GallerySelection> {
  late final _order = List.of(widget.before);

  void _move(int from, int to) => setState(() {
    _order.insert(to, _order.removeAt(from));
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final changed = !listEquals(_order, widget.before);
    return AlertDialog(
      title: Text(l.assistantGalleryChoose),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: CampusSpace.sm,
          children: [
            Text(l.assistantGallerySelectionHelp),
            if (_order.isEmpty) Text(l.assistantGalleryEmpty),
            for (final (index, id) in _order.indexed)
              Row(
                key: ValueKey(id),
                children: [
                  _thumbnail(context, widget.assets[id]!, index, _order.length),
                  Expanded(
                    child: Wrap(
                      children: [
                        IconButton(
                          tooltip: l.assistantGallerySetCover,
                          onPressed: index == 0 ? null : () => _move(index, 0),
                          icon: const Icon(Icons.vertical_align_top),
                        ),
                        IconButton(
                          tooltip: l.assistantGalleryMoveUp,
                          onPressed: index == 0
                              ? null
                              : () => _move(index, index - 1),
                          icon: const Icon(Icons.keyboard_arrow_up),
                        ),
                        IconButton(
                          tooltip: l.assistantGalleryMoveDown,
                          onPressed: index == _order.length - 1
                              ? null
                              : () => _move(index, index + 1),
                          icon: const Icon(Icons.keyboard_arrow_down),
                        ),
                        IconButton(
                          tooltip: l.assistantGalleryDetach,
                          onPressed: () => setState(() => _order.remove(id)),
                          icon: const Icon(Icons.link_off),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            if (changed)
              TextButton(
                onPressed: () => setState(() {
                  _order
                    ..clear()
                    ..addAll(widget.before);
                }),
                child: Text(l.assistantGalleryReset),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.consentCancel),
        ),
        FilledButton(
          onPressed: changed
              ? () => Navigator.pop(context, List<String>.unmodifiable(_order))
              : null,
          child: Text(l.assistantGalleryReview),
        ),
      ],
    );
  }
}

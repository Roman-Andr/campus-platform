import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show DeviceGestureSettings, DragStartBehavior;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_upload.dart';
import '../data/assistant_photo_raster.dart';

final assistantPhotoEncoderProvider = Provider((ref) => encodeAssistantPhoto);

/// This dialog owns all intermediate pixels. Only the new PNG leaves the
/// dialog and only if the user explicitly accepts it.
class AssistantPhotoEditor extends ConsumerStatefulWidget {
  const AssistantPhotoEditor({
    required this.source,
    required this.config,
    super.key,
  });

  final Uint8List source;
  final PhotoConfig config;

  @override
  ConsumerState<AssistantPhotoEditor> createState() =>
      _AssistantPhotoEditorState();
}

class _AssistantPhotoEditorState extends ConsumerState<AssistantPhotoEditor> {
  ui.Image? _image;
  ui.Image? _undo;
  Offset? _dragStart;
  Rect? _selection;
  AssistantPhotoOperation? _selectionTool;
  bool _modified = false;
  bool _modifiedBeforeUndo = false;
  bool _working = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  Future<void> _decode() async {
    try {
      final decoded = await decodeAssistantPhoto(widget.source, widget.config);
      if (!mounted) {
        decoded.dispose();
        return;
      }
      setState(() {
        _image = decoded;
        _working = false;
      });
    } on Object {
      _showError();
    }
  }

  void _showError() {
    if (!mounted) return;
    setState(() {
      _error = true;
      _working = false;
    });
  }

  void _select(AssistantPhotoOperation tool) => setState(() {
    _error = false;
    _selectionTool = tool;
    _selection = null;
  });

  void _unselect() => setState(() {
    _selectionTool = null;
    _selection = null;
  });

  Offset _normalized(Offset point, Size size) => Offset(
    (point.dx / size.width).clamp(0, 1).toDouble(),
    (point.dy / size.height).clamp(0, 1).toDouble(),
  );

  void _startDrag(Offset position, Size size) {
    _dragStart = _normalized(position, size);
    setState(() => _selection = null);
  }

  void _moveDrag(Offset position, Size size) {
    if (_dragStart case final start?) {
      setState(
        () => _selection = Rect.fromPoints(start, _normalized(position, size)),
      );
    }
  }

  Future<void> _apply(AssistantPhotoOperation operation) async {
    final current = _image;
    if (_working || current == null) return;
    setState(() {
      _working = true;
      _error = false;
    });
    try {
      final edited = await transformAssistantPhoto(
        current,
        operation,
        selection: _selection,
      );
      if (!mounted) {
        edited.dispose();
        return;
      }
      _undo?.dispose();
      setState(() {
        _modifiedBeforeUndo = _modified;
        _modified = true;
        _undo = current;
        _image = edited;
        _selectionTool = null;
        _selection = null;
        _working = false;
      });
    } on Object {
      _showError();
    }
  }

  void _undoEdit() {
    final discarded = _image;
    setState(() {
      _image = _undo;
      _undo = null;
      _modified = _modifiedBeforeUndo;
      _selection = null;
      _selectionTool = null;
      _error = false;
    });
    // The old image may still be attached to the current painted frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => discarded?.dispose());
  }

  Future<void> _save() async {
    final image = _image;
    if (_working || image == null || !_modified || _selectionTool != null) {
      return;
    }
    setState(() {
      _working = true;
      _error = false;
    });
    try {
      final encode = ref.read(assistantPhotoEncoderProvider);
      final bytes = await encode(image, widget.config.maxBytes);
      // The dialog stays mounted throughout its dismissal animation.
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, bytes);
      }
    } on Object {
      _showError();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _undo?.dispose();
    super.dispose();
  }

  Rect? _snappedSelection(ui.Image image) {
    final selected = _selection;
    if (selected == null || selected.isEmpty) return null;
    final pixels = assistantPhotoSelectionPixels(
      image,
      selected,
      crop: _selectionTool == AssistantPhotoOperation.crop,
    );
    return pixels.isEmpty ? null : pixels;
  }

  Widget _preview(ui.Image image, double maxHeight) => SizedBox(
    width: 440,
    height: maxHeight,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final ratio = image.width / image.height;
        final width = constraints.maxWidth < maxHeight * ratio
            ? constraints.maxWidth
            : maxHeight * ratio;
        final size = Size(width, width / ratio);
        final canSelect = !_working && _selectionTool != null;
        final theme = Theme.of(context).colorScheme;
        return Center(
          child: SizedBox.fromSize(
            size: size,
            child: GestureDetector(
              key: const ValueKey('assistant-photo-edit-preview'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: canSelect
                  ? (details) => _startDrag(details.localPosition, size)
                  : null,
              onPanUpdate: canSelect
                  ? (details) => _moveDrag(details.localPosition, size)
                  : null,
              onPanEnd: canSelect ? (_) => _dragStart = null : null,
              onPanCancel: canSelect ? () => _dragStart = null : null,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RawImage(image: image, fit: BoxFit.fill),
                  if (_snappedSelection(image) case final rect?)
                    Positioned.fromRect(
                      rect: Rect.fromLTRB(
                        rect.left * size.width / image.width,
                        rect.top * size.height / image.height,
                        rect.right * size.width / image.width,
                        rect.bottom * size.height / image.height,
                      ),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: theme.primary, width: 2),
                            color: theme.primary.withValues(alpha: 0.2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final image = _image;
    final ready = !_working && image != null;
    final hasSelection = image != null && _snappedSelection(image) != null;
    final selectionTool = _selectionTool;
    final previewHeight = (MediaQuery.sizeOf(context).height * 0.42)
        .clamp(90.0, 280.0)
        .toDouble();
    return AlertDialog(
      title: Text(l10n.assistantPhotoEdit),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: CampusSpace.sm,
          children: [
            if (_working) const LinearProgressIndicator(),
            if (image != null)
              // Claim the first movement on the image before the surrounding
              // scroll view can interpret a vertical selection as scrolling.
              MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  gestureSettings: const DeviceGestureSettings(touchSlop: 0),
                ),
                child: _preview(image, previewHeight),
              ),
            if (_error) Text(l10n.assistantPhotoEditFailed),
            if (selectionTool != null) Text(l10n.assistantPhotoEditDrag),
            if (selectionTool == null)
              Wrap(
                spacing: CampusSpace.xs,
                children: [
                  OutlinedButton(
                    onPressed: ready
                        ? () => _select(AssistantPhotoOperation.crop)
                        : null,
                    child: Text(l10n.assistantPhotoEditCrop),
                  ),
                  OutlinedButton(
                    onPressed: ready
                        ? () => _apply(AssistantPhotoOperation.rotateRight)
                        : null,
                    child: Text(l10n.assistantPhotoEditRotate),
                  ),
                  OutlinedButton(
                    onPressed: ready
                        ? () => _select(AssistantPhotoOperation.redact)
                        : null,
                    child: Text(l10n.assistantPhotoEditMask),
                  ),
                  TextButton(
                    onPressed: ready && _undo != null ? _undoEdit : null,
                    child: Text(l10n.assistantPhotoEditUndo),
                  ),
                ],
              )
            else
              Wrap(
                spacing: CampusSpace.xs,
                children: [
                  OutlinedButton(
                    onPressed: ready && hasSelection
                        ? () => _apply(selectionTool)
                        : null,
                    child: Text(l10n.assistantPhotoEditApply),
                  ),
                  TextButton(
                    onPressed: ready ? _unselect : null,
                    child: Text(l10n.assistantPhotoEditClearSelection),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent == true) {
              Navigator.pop(context);
            }
          },
          child: Text(l10n.consentCancel),
        ),
        FilledButton(
          onPressed: ready && _modified && selectionTool == null ? _save : null,
          child: Text(l10n.assistantPhotoEditUse),
        ),
      ],
    );
  }
}

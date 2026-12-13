import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../data/assistant_attachments_api.dart';
import 'assistant_bookmarks.dart';

class AssistantAttachments extends ConsumerStatefulWidget {
  const AssistantAttachments({
    required this.conversationId,
    required this.owner,
    required this.sourceSession,
    required this.canReuse,
    required this.draftPhotoIds,
    super.key,
  });

  final String conversationId;
  final Object owner;
  final CancelToken sourceSession;
  final bool canReuse;
  final Set<String> draftPhotoIds;

  @override
  ConsumerState<AssistantAttachments> createState() =>
      _AssistantAttachmentsState();
}

class _AssistantAttachmentsState extends ConsumerState<AssistantAttachments> {
  final _cancel = CancelToken();
  final _photos = <AssistantRetainedPhoto>[];
  String? _cursor;
  Object? _error;
  bool _busy = false;
  bool _loaded = false;
  String? _preview;

  bool get _active =>
      mounted &&
      !_cancel.isCancelled &&
      !widget.sourceSession.isCancelled &&
      identical(widget.owner, assistantBookmarkOwner(ref));

  @override
  void initState() {
    super.initState();
    ref.listenManual(authStatusProvider, (_, _) {
      if (!_active) _cancel.cancel();
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _load({String? cursor}) async {
    if (_busy || !_active) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(assistantAttachmentsApiProvider)
          .list(widget.conversationId, _cancel, cursor: cursor);
      if (!_active) return;
      setState(() {
        if (cursor == null) _photos.clear();
        _photos.addAll(page.items);
        _cursor = page.nextPage;
        _loaded = true;
      });
    } on Object catch (error) {
      if (_active) setState(() => _error = error);
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _reuse(AssistantRetainedPhoto photo) async {
    if (_busy ||
        !_active ||
        !widget.canReuse ||
        ModalRoute.isCurrentOf(context) != true ||
        widget.draftPhotoIds.contains(photo.id)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Check the original immediately before putting it in the local draft.
      await ref
          .read(assistantAttachmentsApiProvider)
          .photo(widget.conversationId, photo.id, _cancel);
      if (mounted && _active && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, photo);
      }
    } on Object catch (error) {
      if (!_active) return;
      final failure = ApiFailure.from(error);
      setState(() {
        if (failure is ProblemFailure && failure.status == 404) {
          _photos.removeWhere((item) => item.id == photo.id);
        }
        _error = error;
      });
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(authStatusProvider);
    return FutureBuilder(
      future: widget.sourceSession.whenCancel,
      builder: (context, _) {
        if (_active) return _content(context);
        final route = ModalRoute.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route != null && route.isActive) {
            route.navigator?.removeRoute(route);
          }
        });
        return const SizedBox.shrink();
      },
    );
  }

  Widget _content(BuildContext context) {
    final l10n = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final photoId = _preview;
    return AlertDialog(
      title: Text(l10n.assistantSavedPhotos),
      content: SizedBox(
        width: CampusGeometry.readingWidth,
        height: MediaQuery.sizeOf(context).height * .52,
        child: photoId != null
            ? _AssistantAttachmentPreview(
                key: ValueKey(photoId),
                conversationId: widget.conversationId,
                photoId: photoId,
                active: () => _active,
              )
            : Column(
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_error case final error?)
                    InlineNotice(
                      message: apiFailureMessage(l10n, error),
                      tone: NoticeTone.error,
                      action: TextButton(
                        onPressed: _busy ? null : _load,
                        child: Text(l10n.errorRetry),
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      children: [
                        if (_loaded && _photos.isEmpty && _cursor == null)
                          Text(l10n.assistantAttachmentsEmpty),
                        for (final photo in _photos)
                          ListTile(
                            leading: const Icon(Icons.image_outlined),
                            title: Text(l10n.assistantPhoto),
                            subtitle: Text(
                              dates.formatMediumDate(photo.createdAt.toLocal()),
                            ),
                            onTap: _busy
                                ? null
                                : () => setState(() => _preview = photo.id),
                            trailing: IconButton(
                              icon: const Icon(Icons.attach_file),
                              tooltip: l10n.assistantAttachmentReuse,
                              onPressed:
                                  !_busy &&
                                      widget.canReuse &&
                                      !widget.draftPhotoIds.contains(photo.id)
                                  ? () => _reuse(photo)
                                  : null,
                            ),
                          ),
                        if (_cursor case final cursor?)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _load(cursor: cursor),
                            child: Text(l10n.assistantEarlier),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        if (_preview != null)
          TextButton(
            onPressed: () => setState(() => _preview = null),
            child: Text(l10n.assistantSavedPhotos),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.consentCancel),
        ),
      ],
    );
  }
}

class _AssistantAttachmentPreview extends ConsumerStatefulWidget {
  const _AssistantAttachmentPreview({
    required this.conversationId,
    required this.photoId,
    required this.active,
    super.key,
  });

  final String conversationId;
  final String photoId;
  final bool Function() active;

  @override
  ConsumerState<_AssistantAttachmentPreview> createState() =>
      _AssistantAttachmentPreviewState();
}

class _AssistantAttachmentPreviewState
    extends ConsumerState<_AssistantAttachmentPreview> {
  final _cancel = CancelToken();
  NetworkImage? _image;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!widget.active()) return;
    try {
      final result = await ref
          .read(assistantAttachmentsApiProvider)
          .photo(widget.conversationId, widget.photoId, _cancel);
      if (mounted && widget.active()) {
        setState(() => _image = NetworkImage(result.url));
      }
    } on Object catch (error) {
      if (mounted && widget.active()) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    unawaited(_image?.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch ((_image, _error)) {
    (final image?, _) => Image(
      image: image,
      fit: BoxFit.contain,
      semanticLabel: context.l10n.assistantPhoto,
      errorBuilder: (context, error, trace) =>
          const PhotoPlaceholder(icon: Icons.broken_image_outlined),
    ),
    (_, final error?) => InlineNotice(
      message: apiFailureMessage(context.l10n, error),
      tone: NoticeTone.error,
    ),
    _ => const Center(child: CircularProgressIndicator()),
  };
}

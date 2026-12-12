import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../data/assistant_bookmarks_api.dart';

Object? assistantBookmarkOwner(WidgetRef ref) =>
    ref.read(authStatusProvider).asData?.value ==
        AuthenticationStatus.authenticated
    ? ref.read(authStorageProvider).current?.sessionIdentity
    : null;

// A replaced account must not see these labels or complete old interactions.
mixin _BookmarkSession<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final _cancel = CancelToken();
  Object? get _owner;

  bool get _active =>
      mounted &&
      !_cancel.isCancelled &&
      _owner != null &&
      identical(_owner, assistantBookmarkOwner(ref));

  @override
  void initState() {
    super.initState();
    ref.listenManual(authStatusProvider, (_, next) {
      if (next.asData?.value != AuthenticationStatus.authenticated ||
          !identical(_owner, assistantBookmarkOwner(ref))) {
        _cancel.cancel();
      }
    });
  }

  bool _watchSession() {
    ref.watch(authStatusProvider);
    return _active;
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }
}

/// Global, owner-only saved pointers, not another copy of the dialogue.
class AssistantBookmarksScreen extends ConsumerStatefulWidget {
  const AssistantBookmarksScreen({
    this.openingOwner,
    required this.onOpen,
    super.key,
  });

  final Object? openingOwner;
  final Future<void> Function(AssistantBookmarkOutput) onOpen;

  @override
  ConsumerState<AssistantBookmarksScreen> createState() =>
      _AssistantBookmarksState();
}

class _AssistantBookmarksState extends ConsumerState<AssistantBookmarksScreen>
    with _BookmarkSession<AssistantBookmarksScreen> {
  @override
  late final Object? _owner;
  final _keys = MutationKeys();
  final _bookmarks = <AssistantBookmarkOutput>[];
  String? _next;
  bool _busy = false;
  Object? _error;

  AssistantBookmarksApi get _api => ref.read(assistantBookmarksApiProvider);

  @override
  void initState() {
    _owner = widget.openingOwner ?? assistantBookmarkOwner(ref);
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({String? cursor}) => _run(() async {
    final page = await _api.list(_cancel, cursor: cursor);
    if (!_active) return;
    setState(() {
      if (cursor == null) _bookmarks.clear();
      _bookmarks.addAll(
        page.items.where(
          (row) =>
              row.part == AssistantBookmarkPart.prompt ||
              row.part == AssistantBookmarkPart.answer,
        ),
      );
      _next = page.nextPage;
    });
  });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_active) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (_active) setState(() => _error = error);
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _open(AssistantBookmarkOutput item) async {
    if (!_active) return;
    await widget.onOpen(item);
    if (!_active) return;
    // The original or its conversation could have been removed while open.
    setState(() {
      _bookmarks.clear();
      _next = null;
    });
    await _load();
  }

  Future<void> _rename(AssistantBookmarkOutput item) async {
    if (!_active) return;
    final updated = await _editBookmark(
      context,
      item.turnId,
      item.part,
      owner: _owner!,
      existing: item,
    );
    if (!_active || updated == null) return;
    final index = _bookmarks.indexWhere((row) => row.id == updated.id);
    if (index >= 0) setState(() => _bookmarks[index] = updated);
  }

  Future<void> _remove(AssistantBookmarkOutput item) => _run(() async {
    final intent = 'remove:${item.id}';
    await _api.remove(item, _keys.of(intent), _cancel);
    _keys.done(intent);
    if (!_active) return;
    setState(() => _bookmarks.removeWhere((row) => row.id == item.id));
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!_watchSession()) {
      return Scaffold(appBar: AppBar(title: Text(l10n.assistantBookmarks)));
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.assistantBookmarks)),
      body: SafeArea(
        child: Column(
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
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: CampusSpace.page,
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (!_busy && _error == null && _bookmarks.isEmpty)
                      Text(l10n.assistantBookmarksEmpty),
                    for (final item in _bookmarks)
                      ListTile(
                        key: ValueKey(item.id),
                        leading: const Icon(Icons.bookmark_outline),
                        title: Text(item.label ?? _partTitle(l10n, item.part)),
                        subtitle: Text(
                          MaterialLocalizations.of(context)
                              .formatMediumDate(item.createdAt.toLocal()),
                        ),
                        onTap: _busy ? null : () => _open(item),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: l10n.assistantBookmarkRename,
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: _busy ? null : () => _rename(item),
                            ),
                            IconButton(
                              tooltip: l10n.assistantBookmarkRemove,
                              icon: const Icon(Icons.bookmark_remove_outlined),
                              onPressed: _busy ? null : () => _remove(item),
                            ),
                          ],
                        ),
                      ),
                    if (_next case final cursor?)
                      TextButton(
                        onPressed: _busy ? null : () => _load(cursor: cursor),
                        child: Text(l10n.assistantBookmarksEarlier),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _partTitle(AppLocalizations l10n, AssistantBookmarkPart part) =>
    switch (part) {
      AssistantBookmarkPart.prompt => l10n.assistantBookmarkPrompt,
      _ => l10n.assistantBookmarkAnswer,
    };

class AssistantBookmarkButton extends ConsumerWidget {
  const AssistantBookmarkButton({
    required this.turnId,
    required this.part,
    required this.enabled,
    super.key,
  });

  final String turnId;
  final AssistantBookmarkPart part;
  final bool enabled;

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final owner = assistantBookmarkOwner(ref);
    if (owner == null) return;
    final result = await _editBookmark(context, turnId, part, owner: owner);
    if (!context.mounted ||
        result == null ||
        !identical(owner, assistantBookmarkOwner(ref))) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.assistantBookmarkSaved)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return IconButton(
      tooltip: switch (part) {
        AssistantBookmarkPart.prompt => l10n.assistantBookmarkSavePrompt,
        _ => l10n.assistantBookmarkSaveAnswer,
      },
      icon: const Icon(Icons.bookmark_add_outlined),
      onPressed: enabled ? () => _save(context, ref) : null,
    );
  }
}

Future<AssistantBookmarkOutput?> _editBookmark(
  BuildContext context,
  String turnId,
  AssistantBookmarkPart part, {
  required Object owner,
  AssistantBookmarkOutput? existing,
}) => showCampusDialog<AssistantBookmarkOutput>(
  context: context,
  builder: (context) => _BookmarkLabel(
    turnId: turnId,
    part: part,
    owner: owner,
    existing: existing,
  ),
);

class _BookmarkLabel extends ConsumerStatefulWidget {
  const _BookmarkLabel({
    required this.turnId,
    required this.part,
    required this.owner,
    required this.existing,
  });

  final String turnId;
  final AssistantBookmarkPart part;
  final Object owner;
  final AssistantBookmarkOutput? existing;

  @override
  ConsumerState<_BookmarkLabel> createState() => _BookmarkLabelState();
}

class _BookmarkLabelState extends ConsumerState<_BookmarkLabel>
    with _BookmarkSession<_BookmarkLabel> {
  @override
  Object get _owner => widget.owner;
  final _keys = MutationKeys();
  late final _label = TextEditingController(text: widget.existing?.label);
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_active) return;
    final label = _label.text.trim();
    final intent = '${widget.turnId}/${widget.part.toJson()}/$label';
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final row = await ref
          .read(assistantBookmarksApiProvider)
          .save(
            widget.turnId,
            widget.part,
            label.isEmpty && widget.existing == null ? null : label,
            _keys.of(intent),
            _cancel,
          );
      if (!mounted || !_active) return;
      _keys.done(intent);
      Navigator.of(context).pop(row);
    } on Object catch (error) {
      if (_active) setState(() => _error = error);
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!_watchSession()) {
      final route = ModalRoute.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      });
      return const SizedBox.shrink();
    }
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? l10n.assistantBookmarkSave
            : l10n.assistantBookmarkRename,
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _label,
            autofocus: true,
            maxLength: 80,
            enabled: !_busy,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(labelText: l10n.assistantBookmarkLabel),
          ),
          if (_error case final error?)
            InlineNotice(
              message: apiFailureMessage(l10n, error),
              tone: NoticeTone.error,
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.consentCancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(l10n.assistantBookmarkSave),
        ),
      ],
    );
  }
}

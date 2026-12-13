import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/api_client.dart' show CommentOutput, PostStatus;

final class PageCommentScope {
  PageCommentScope({
    required this.pageId,
    required this.postId,
    required this.owner,
  });

  final String pageId;
  final String postId;
  final Object owner;
}

typedef PageCommentPage = ({
  List<CommentOutput> items,
  int? nextOffset,
  bool canComment,
});

typedef ReadPageComments = Future<PageCommentPage> Function(
  PageCommentScope scope,
  int offset,
  int limit,
  CancelToken cancel,
);

typedef WritePageComment = Future<CommentOutput> Function(
  PageCommentScope scope,
  ({String body, String? parentId, String key}) intent,
  CancelToken cancel,
);

typedef ManagePageComment = Future<void> Function(
  PageCommentScope scope,
  ({String commentId, String? body, String key}) intent,
  CancelToken cancel,
);

typedef PageCommentManagementLabels = ({
  String edit,
  String delete,
  String hide,
  String cancel,
  String save,
  String confirmDelete,
  String confirmHide,
  String failed,
  String uncertain,
});

/// Optional host wiring for individual actions. A successful callback means
/// the server acknowledged the mutation, never that the local row is current.
final class PageCommentManagement {
  const PageCommentManagement({
    required this.labels,
    this.edit,
    this.delete,
    this.hide,
  });

  final PageCommentManagementLabels labels;
  final ManagePageComment? edit;
  final ManagePageComment? delete;
  final ManagePageComment? hide;
}

enum _CommentAction { edit, delete, hide }

/// Only classify confirmed canonical problems. An unknown write error must
/// be treated as uncertain, never as proof that nothing was committed.
enum PageCommentFailureKind {
  accessLost,
  parentGone,
  writeForbidden,
  rejected,
  retryable,
}

final class PageCommentFailure implements Exception {
  const PageCommentFailure(this.kind);
  final PageCommentFailureKind kind;
}

typedef PageCommentLabels = ({
  String title,
  String close,
  String empty,
  String more,
  String refresh,
  String retry,
  String send,
  String draft,
  String reply,
  String clearReply,
  String deleted,
  String hidden,
  String quoteUnavailable,
  String readOnly,
  String loadFailed,
  String notAvailable,
  String writeFailed,
  String uncertain,
  String posted,
});

/// No API/provider or storage initialization in build. The parent owns
/// current page/post/session eligibility and sends changes synchronously
/// through an injected signal whenever that eligibility may have changed.
class PageCommentThread extends StatefulWidget {
  const PageCommentThread({
    required this.scope,
    required this.read,
    required this.write,
    required this.sourceIsCurrent,
    required this.sourceChanges,
    required this.labels,
    this.newKey,
    this.management,
    super.key,
  });

  final PageCommentScope scope;
  final ReadPageComments read;
  final WritePageComment write;
  final bool Function() sourceIsCurrent;
  final Stream<void> sourceChanges;
  final PageCommentLabels labels;
  final String Function()? newKey;
  final PageCommentManagement? management;

  @override
  State<PageCommentThread> createState() => _PageCommentThreadState();
}

class _PageCommentThreadState extends State<PageCommentThread> {
  static const _pageSize = 20;
  static const _limit = 200;
  static const _maxBody = 2000;
  static const _retryWindow = Duration(minutes: 5);

  final _draft = TextEditingController();
  final _editor = TextEditingController();
  final _rows = <String, CommentOutput>{};
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _source;
  CancelToken? _request;
  Timer? _sendExpiry;
  ({String body, String? parentId, String key})? _intent;
  CommentOutput? _reply;
  ({_CommentAction action, CommentOutput row})? _management;
  int? _next;
  int? _retryOffset;
  bool _loaded = false;
  bool _atEnd = false;
  bool _canComment = false;
  bool _sending = false;
  bool _uncertain = false;
  bool _retired = false;
  bool _wasCurrent = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _source = widget.sourceChanges.listen((_) {
      if (!widget.sourceIsCurrent()) _retire();
    });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _retire();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load(0));
    });
  }

  @override
  void didUpdateWidget(PageCommentThread oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scope, widget.scope) ||
        !identical(oldWidget.sourceChanges, widget.sourceChanges)) {
      _retire();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (_wasCurrent && !current && !_retired) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _retire();
      });
    }
    _wasCurrent = current;
  }

  @override
  void dispose() {
    _request?.cancel();
    _sendExpiry?.cancel();
    unawaited(_source.cancel());
    _lifecycle.dispose();
    _draft.dispose();
    _editor.dispose();
    super.dispose();
  }

  bool _canAct() =>
      mounted &&
      !_retired &&
      widget.sourceIsCurrent() &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  bool _current(CancelToken request, PageCommentScope scope) {
    if (!identical(_request, request) ||
        request.isCancelled ||
        !identical(widget.scope, scope)) {
      return false;
    }
    if (!_canAct()) {
      _retire();
      return false;
    }
    return true;
  }

  void _retire() {
    if (!mounted || _retired) return;
    _request?.cancel();
    _sendExpiry?.cancel();
    _draft.clear();
    _editor.clear();
    final notice = _sending && _management != null
        ? widget.management?.labels.uncertain
        : null;
    setState(() {
      _management = null;
      _uncertain |= _sending;
      _sending = false;
      _retired = true;
      _request = null;
      _rows.clear();
      _reply = null;
      _intent = null;
      _notice = notice;
    });
  }

  Future<void> _load(int offset) async {
    if (!_canAct() || _request != null || _uncertain || _management != null) {
      return;
    }
    final scope = widget.scope;
    final request = CancelToken();
    setState(() {
      _request = request;
      _retryOffset = null;
      _notice = null;
    });
    try {
      final page = await widget.read(scope, offset, _pageSize, request);
      if (!_current(request, scope)) return;
      final next = page.nextOffset;
      if (page.items.length > _pageSize ||
          (next != null && (next <= offset || next > offset + _pageSize))) {
        throw const FormatException('Invalid comment page');
      }
      final retained = offset == 0 ? <String, CommentOutput>{} : Map.of(_rows);
      for (final row in page.items) {
        if (!retained.containsKey(row.id) && retained.length < _limit) {
          retained[row.id] = row;
        }
      }
      if (!page.canComment) _draft.clear();
      setState(() {
        _loaded = true;
        _request = null;
        _canComment = page.canComment;
        _atEnd = next == null;
        _next = retained.length >= _limit || (next ?? 0) >= _limit
            ? null
            : next;
        _rows
          ..clear()
          ..addAll(retained);
        if (!page.canComment ||
            (_reply != null && !identical(_rows[_reply!.id], _reply))) {
          _reply = null;
        }
        if (!page.canComment) _intent = null;
      });
    } on Object catch (error) {
      if (!_current(request, scope)) return;
      if (error is PageCommentFailure &&
          error.kind == PageCommentFailureKind.accessLost) {
        _retire();
        return;
      }
      setState(() {
        _request = null;
        _retryOffset = offset;
        _notice = widget.labels.loadFailed;
      });
    }
  }

  void _selectReply(CommentOutput? row) {
    if (!_canAct() ||
        !_canComment ||
        _request != null ||
        _uncertain ||
        _management != null) {
      return;
    }
    if (row != null &&
        (row.status != PostStatus.published ||
            row.parentId != null ||
            !identical(_rows[row.id], row))) {
      return;
    }
    setState(() {
      _reply = row;
      _intent = null;
      _notice = null;
    });
  }

  Future<void> _send() async {
    if (!_canAct() || !_canComment || _request != null || _management != null) {
      return;
    }
    final scope = widget.scope;
    final text = _draft.text.trim();
    final reply = _reply;
    if (text.isEmpty ||
        text.runes.length > _maxBody ||
        (reply != null && !identical(_rows[reply.id], reply))) {
      return;
    }
    final previous = _intent;
    final reuse =
        previous != null &&
        _sendExpiry?.isActive == true &&
        previous.body == text &&
        previous.parentId == reply?.id;
    if (_uncertain && !reuse) {
      _retire();
      return;
    }
    final intent = reuse
        ? previous
        : (
            body: text,
            parentId: reply?.id,
            key: widget.newKey?.call() ?? const Uuid().v7(),
          );
    if (!reuse) {
      _sendExpiry?.cancel();
      // Conservatively cap retries well below the standard server receipt TTL.
      _sendExpiry = Timer(_retryWindow, () {
        if (_intent?.key == intent.key && (_sending || _uncertain)) _retire();
      });
    }
    final request = CancelToken();
    final wasUncertain = _uncertain;
    setState(() {
      _intent = intent;
      _request = request;
      _sending = true;
      _notice = null;
    });
    try {
      final result = await widget.write(scope, intent, request);
      if (!_current(request, scope)) return;
      if (result.parentId != intent.parentId ||
          result.status != PostStatus.published ||
          result.id.isEmpty) {
        throw const FormatException('Unexpected comment receipt');
      }
      _sendExpiry?.cancel();
      _draft.clear();
      setState(() {
        _request = null;
        _sending = false;
        _uncertain = false;
        _reply = null;
        _intent = null;
        // Do not splice into a partially loaded oldest-first thread.
        if (_atEnd && _retryOffset == null && _rows.length < _limit) {
          _rows.putIfAbsent(result.id, () => result);
        }
        _notice = widget.labels.posted;
      });
    } on Object catch (error) {
      if (!_current(request, scope)) return;
      final kind = error is PageCommentFailure ? error.kind : null;
      if (kind == PageCommentFailureKind.accessLost ||
          (wasUncertain &&
              kind != null &&
              kind != PageCommentFailureKind.retryable)) {
        _uncertain = wasUncertain;
        if (!wasUncertain) _sending = false;
        _retire();
        return;
      }
      setState(() {
        _request = null;
        _sending = false;
        _uncertain = wasUncertain || kind == null;
        _notice = _uncertain
            ? widget.labels.uncertain
            : widget.labels.writeFailed;
        if (kind == PageCommentFailureKind.parentGone) {
          _reply = null;
          _intent = null;
        } else if (kind == PageCommentFailureKind.writeForbidden) {
          _canComment = false;
          _reply = null;
          _intent = null;
          _draft.clear();
        } else if (kind == PageCommentFailureKind.rejected) {
          _intent = null;
        }
      });
    }
  }

  ManagePageComment? _allowedAction(_CommentAction action, CommentOutput row) {
    final management = widget.management;
    if (management == null || !identical(_rows[row.id], row)) return null;
    return switch (action) {
      _CommentAction.edit =>
        row.canEdit && row.status == PostStatus.published
            ? management.edit
            : null,
      _CommentAction.delete =>
        row.canDelete && row.status != PostStatus.deleted
            ? management.delete
            : null,
      _CommentAction.hide =>
        row.canHide && row.status == PostStatus.published
            ? management.hide
            : null,
    };
  }

  void _openManagement(_CommentAction action, CommentOutput row) {
    if (!_canAct() ||
        _request != null ||
        _uncertain ||
        _management != null ||
        _allowedAction(action, row) == null) {
      return;
    }
    _editor.text = action == _CommentAction.edit ? row.body ?? '' : '';
    setState(() {
      _management = (action: action, row: row);
      _notice = null;
    });
  }

  void _cancelManagement() {
    if (!_canAct() || _request != null) return;
    _editor.clear();
    setState(() => _management = null);
  }

  Future<void> _manage() async {
    final selected = _management;
    if (!_canAct() || _request != null || _uncertain || selected == null) {
      return;
    }
    final callback = _allowedAction(selected.action, selected.row);
    final labels = widget.management?.labels;
    if (callback == null || labels == null) {
      _cancelManagement();
      return;
    }
    final body = selected.action == _CommentAction.edit
        ? _editor.text.trim()
        : null;
    if (body != null && (body.isEmpty || body.runes.length > _maxBody)) return;
    final scope = widget.scope;
    final request = CancelToken();
    final key = widget.newKey?.call() ?? const Uuid().v7();
    setState(() {
      _request = request;
      _sending = true;
      _notice = null;
    });
    try {
      await callback(scope, (
        commentId: selected.row.id,
        body: body,
        key: key,
      ), request);
      if (!_current(request, scope)) return;
      // Even replies elsewhere may contain a now-obsolete quote. Drop the
      // projection and refresh it instead of guessing at changed rows.
      _discardManagedProjection(null);
      await _load(0);
    } on Object catch (error) {
      if (!_current(request, scope)) return;
      if (error is PageCommentFailure &&
          error.kind == PageCommentFailureKind.accessLost) {
        _sending = false;
        _retire();
        return;
      }
      final kind = error is PageCommentFailure ? error.kind : null;
      if (kind == PageCommentFailureKind.rejected ||
          kind == PageCommentFailureKind.retryable) {
        // A confirmed rejection did not commit. Keep the draft only while
        // this exact row and its authoritative permission are current.
        if (_allowedAction(selected.action, selected.row) == null) {
          _discardManagedProjection(labels.failed);
        } else {
          setState(() {
            _request = null;
            _sending = false;
            _notice = labels.failed;
          });
        }
        return;
      }
      // For an unknown result, stop all writes until an explicit fresh GET.
      _discardManagedProjection(
        kind == null ? labels.uncertain : labels.failed,
      );
    }
  }

  void _discardManagedProjection(String? notice) {
    _sendExpiry?.cancel();
    _editor.clear();
    setState(() {
      _management = null;
      _request = null;
      _sending = false;
      _rows.clear();
      _reply = null;
      _intent = null;
      _next = null;
      _retryOffset = 0;
      _loaded = false;
      _canComment = false;
      _notice = notice;
    });
  }

  String _actionLabel(
    _CommentAction action,
    PageCommentManagementLabels labels,
  ) => switch (action) {
    _CommentAction.edit => labels.edit,
    _CommentAction.delete => labels.delete,
    _CommentAction.hide => labels.hide,
  };

  Widget _managementControls(
    CommentOutput row,
    PageCommentManagementLabels labels,
  ) {
    final selected = _management;
    if (selected != null && identical(selected.row, row)) {
      final editing = selected.action == _CommentAction.edit;
      final body = _editor.text.trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (editing)
            TextField(
              key: const Key('page-comment-manage-body'),
              controller: _editor,
              readOnly: _request != null,
              maxLength: _maxBody,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: labels.edit),
            )
          else
            Text(
              selected.action == _CommentAction.delete
                  ? labels.confirmDelete
                  : labels.confirmHide,
            ),
          Wrap(
            children: [
              TextButton(
                key: const Key('page-comment-manage-cancel'),
                onPressed: _request == null ? _cancelManagement : null,
                child: Text(labels.cancel),
              ),
              FilledButton(
                key: const Key('page-comment-manage-confirm'),
                onPressed:
                    _request != null ||
                        (editing &&
                            (body.isEmpty || body.runes.length > _maxBody))
                    ? null
                    : _manage,
                child: Text(
                  editing ? labels.save : _actionLabel(selected.action, labels),
                ),
              ),
            ],
          ),
        ],
      );
    }
    return Wrap(
      children: [
        for (final action in _CommentAction.values)
          if (_allowedAction(action, row) != null)
            TextButton(
              key: ValueKey('page-comment-${action.name}-${row.id}'),
              onPressed: selected == null && _request == null && !_uncertain
                  ? () => _openManagement(action, row)
                  : null,
              child: Text(_actionLabel(action, labels)),
            ),
      ],
    );
  }

  Widget _row(CommentOutput row, PageCommentLabels l) {
    final published = row.status == PostStatus.published;
    return Padding(
      key: ValueKey('page-comment-${row.id}'),
      padding: EdgeInsetsDirectional.only(
        top: 8,
        start: row.parentId == null ? 0 : 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (published && row.authorName != null) Text(row.authorName!),
          if (published && row.parentId != null)
            Text(
              row.quote ?? l.quoteUnavailable,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          SelectableText(switch (row.status) {
            PostStatus.published => row.body ?? l.deleted,
            PostStatus.hidden => l.hidden,
            _ => l.deleted,
          }),
          if (published && _canComment && row.parentId == null)
            TextButton(
              key: ValueKey('page-comment-reply-${row.id}'),
              onPressed: _request == null && !_uncertain && _management == null
                  ? () => _selectReply(row)
                  : null,
              child: Text(l.reply),
            ),
          if (widget.management case final management?)
            _managementControls(row, management.labels),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.labels;
    final visible = !_retired && widget.sourceIsCurrent();
    final requestPending = _request != null;
    final busy = requestPending || _management != null;
    final retry = _retryOffset;
    final next = _next;
    final reply = _reply;
    final text = _draft.text.trim();
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        scrollable: true,
        title: Text(l.title),
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!visible)
                Text(
                  _notice ??
                      (_uncertain || _sending ? l.uncertain : l.notAvailable),
                )
              else ...[
                if (requestPending) const LinearProgressIndicator(),
                if (_loaded && _rows.isEmpty) Text(l.empty),
                for (final row in _rows.values) _row(row, l),
                if (_notice case final notice?)
                  Text(notice, key: const Key('page-comment-notice')),
                Wrap(
                  children: [
                    if (retry != null)
                      TextButton(
                        onPressed: busy || _uncertain
                            ? null
                            : () => _load(retry),
                        child: Text(l.retry),
                      )
                    else if (next != null)
                      TextButton(
                        onPressed: busy || _uncertain
                            ? null
                            : () => _load(next),
                        child: Text(l.more),
                      ),
                    if (_loaded)
                      TextButton(
                        onPressed: busy || _uncertain ? null : () => _load(0),
                        child: Text(l.refresh),
                      ),
                  ],
                ),
                if (_loaded && !_canComment) Text(l.readOnly),
                if (_canComment) ...[
                  if (reply != null)
                    Wrap(
                      children: [
                        Text(
                          reply.body ?? l.quoteUnavailable,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        TextButton(
                          onPressed: busy || _uncertain
                              ? null
                              : () => _selectReply(null),
                          child: Text(l.clearReply),
                        ),
                      ],
                    ),
                  TextField(
                    key: const Key('page-comment-draft'),
                    controller: _draft,
                    readOnly: busy || _uncertain,
                    maxLength: _maxBody,
                    maxLines: 3,
                    onChanged: (_) => setState(() {
                      _intent = null;
                      _notice = null;
                    }),
                    decoration: InputDecoration(labelText: l.draft),
                  ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            child: Text(l.close),
          ),
          if (visible && _canComment)
            FilledButton(
              key: const Key('page-comment-send'),
              onPressed: busy || text.isEmpty || text.runes.length > _maxBody
                  ? null
                  : _send,
              child: Text(_uncertain ? l.retry : l.send),
            ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

enum PublicationReactionSurface { pagePost, forumTopic }

/// A fresh identity per viewer epoch, visible source and authoritative seed.
/// The owner is an opaque local session identity, not a credential.
final class PublicationReactionScope {
  PublicationReactionScope.pagePost({
    required String this.pageId,
    required this.publicationId,
    required this.owner,
  }) : surface = PublicationReactionSurface.pagePost;

  PublicationReactionScope.forumTopic({
    required this.publicationId,
    required this.owner,
  }) : surface = PublicationReactionSurface.forumTopic,
       pageId = null;

  final PublicationReactionSurface surface;
  final String? pageId;
  final String publicationId;
  final Object owner;
}

typedef PublicationReactionChoice = ({
  String code,
  String label,
  String? glyph,
});

final class PublicationReactionSnapshot {
  PublicationReactionSnapshot({
    required this.scope,
    required Map<String, int> counts,
    required this.ownKind,
    required this.canReact,
  }) : counts = Map.unmodifiable(counts);

  final PublicationReactionScope scope;
  final Map<String, int> counts;
  final String? ownKind;
  final bool canReact;
}

typedef ReadPublicationReactions = Future<PublicationReactionSnapshot> Function(
  PublicationReactionScope scope,
  CancelToken cancel,
);
typedef SetPublicationReaction = Future<PublicationReactionSnapshot> Function(
  PublicationReactionScope scope,
  ({String? desiredKind, String idempotencyKey}) intent,
  CancelToken cancel,
);

/// Adapters classify only a confirmed response. Arbitrary write errors may
/// have committed, and must preserve the original desired state and key.
enum PublicationReactionFailureKind {
  accessLost,
  rejected,
  retryable,
  refreshFailed,
}

final class PublicationReactionFailure implements Exception {
  const PublicationReactionFailure(this.kind);

  final PublicationReactionFailureKind kind;
}

typedef PublicationReactionLabels = ({
  String load,
  String retry,
  String failed,
  String uncertain,
  String refreshFailed,
  String unavailable,
  String Function(String label, int count) count,
});

/// One accessible non-optimistic strip for an exact top-level publication.
/// The host hydrates initial snapshots in an authorized projection/batch,
/// not by issuing one network read per card as the list mounts.
class PublicationReactionStrip extends StatefulWidget {
  const PublicationReactionStrip({
    required this.scope,
    required this.kinds,
    required this.sourceIsCurrent,
    required this.sourceChanges,
    required this.read,
    required this.setReaction,
    required this.labels,
    this.initial,
    this.readOnOpen = false,
    this.newKey,
    super.key,
  });

  final PublicationReactionScope scope;

  /// Order and labels are supplied by an explicitly agreed publication catalog;
  /// never infer, render or send custom emoji or copy the chat allowlist.
  final List<PublicationReactionChoice> kinds;
  final bool Function() sourceIsCurrent;
  final Stream<void> sourceChanges;
  final ReadPublicationReactions read;
  final SetPublicationReaction setReaction;
  final PublicationReactionLabels labels;
  final PublicationReactionSnapshot? initial;
  final bool readOnOpen;
  final String Function()? newKey;

  @override
  State<PublicationReactionStrip> createState() =>
      _PublicationReactionStripState();
}

class _PublicationReactionStripState extends State<PublicationReactionStrip> {
  late StreamSubscription<void> _source;
  late final AppLifecycleListener _lifecycle;
  CancelToken? _request;
  Timer? _expiry;
  PublicationReactionSnapshot? _summary;
  ({String? desiredKind, String idempotencyKey})? _intent;
  bool _retired = false;
  bool _wasVisible = false;
  bool _retryRead = false;
  bool _retryWrite = false;
  bool _uncertain = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _source = _listen();
    _seed();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _retire();
      },
    );
    if (widget.readOnOpen && _summary == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_read());
      });
    }
  }

  @override
  void didUpdateWidget(PublicationReactionStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sourceChanges, widget.sourceChanges)) {
      unawaited(_source.cancel());
      _source = _listen();
    }
    if (!identical(oldWidget.scope, widget.scope)) {
      _reset();
      _retired = false;
      _seed();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nowVisible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (_wasVisible && !nowVisible && !_retired) {
      final scope = widget.scope;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(scope, widget.scope)) _retire();
      });
    }
    _wasVisible = nowVisible;
  }

  @override
  void dispose() {
    _request?.cancel();
    _expiry?.cancel();
    unawaited(_source.cancel());
    _lifecycle.dispose();
    super.dispose();
  }

  StreamSubscription<void> _listen() => widget.sourceChanges.listen((_) {
    if (!widget.sourceIsCurrent()) _retire();
  });

  void _seed() {
    final seed = widget.initial;
    if (seed != null && _valid(seed, widget.scope)) _summary = seed;
  }

  bool _valid(
    PublicationReactionSnapshot value,
    PublicationReactionScope scope,
  ) {
    final own = value.ownKind;
    return identical(value.scope, scope) &&
        value.counts.length <= 32 &&
        value.counts.entries.every(
          (pair) => pair.key.length <= 32 && pair.value >= 0,
        ) &&
        (own == null || (own.length <= 32 && (value.counts[own] ?? 0) > 0));
  }

  bool _canAct() =>
      mounted &&
      !_retired &&
      widget.sourceIsCurrent() &&
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  bool _isCurrent(PublicationReactionScope scope, CancelToken cancel) {
    if (!identical(_request, cancel) ||
        cancel.isCancelled ||
        !identical(widget.scope, scope)) {
      return false;
    }
    if (!_canAct()) {
      _retire();
      return false;
    }
    return true;
  }

  void _reset() {
    _request?.cancel();
    _expiry?.cancel();
    _request = null;
    _summary = null;
    _intent = null;
    _retryRead = false;
    _retryWrite = false;
    _uncertain = false;
    _notice = null;
  }

  void _retire() {
    if (!mounted || _retired) return;
    setState(() {
      _reset();
      _retired = true;
    });
  }

  Future<void> _read() async {
    if (!_canAct() || _request != null || (_uncertain && !_retryRead)) return;
    final scope = widget.scope;
    final cancel = CancelToken();
    setState(() {
      _request = cancel;
      _notice = null;
    });
    try {
      final answer = await widget.read(scope, cancel);
      if (!_isCurrent(scope, cancel)) return;
      if (!_valid(answer, scope)) {
        throw const FormatException('Invalid reaction snapshot');
      }
      setState(() {
        _request = null;
        _summary = answer;
        _intent = null;
        _retryWrite = false;
        _retryRead = false;
        _uncertain = false;
      });
    } on Object catch (error) {
      if (!_isCurrent(scope, cancel)) return;
      if (error is PublicationReactionFailure &&
          error.kind == PublicationReactionFailureKind.accessLost) {
        _retire();
        return;
      }
      setState(() {
        _request = null;
        _retryRead = true;
        _notice = widget.labels.failed;
      });
    }
  }

  bool _supportedOwn(PublicationReactionSnapshot snapshot) =>
      snapshot.ownKind == null ||
      widget.kinds.any((kind) => kind.code == snapshot.ownKind);

  bool _writesAllowed(PublicationReactionSnapshot? snapshot) =>
      snapshot != null && snapshot.canReact && _supportedOwn(snapshot);

  Future<void> _select(String code) async {
    if (!_canAct() ||
        _request != null ||
        _retryRead ||
        _retryWrite ||
        !_writesAllowed(_summary) ||
        !widget.kinds.any((kind) => kind.code == code)) {
      return;
    }
    final intent = (
      desiredKind: _summary!.ownKind == code ? null : code,
      idempotencyKey: widget.newKey?.call() ?? const Uuid().v7(),
    );
    await _write(intent);
  }

  Future<void> _retry() async {
    final intent = _intent;
    if (intent == null || !_retryWrite) return;
    if (_expiry?.isActive != true) {
      _expire(intent.idempotencyKey);
      return;
    }
    await _write(intent);
  }

  void _expire(String key) {
    if (!mounted || _intent?.idempotencyKey != key) return;
    _request?.cancel();
    setState(() {
      _request = null;
      _intent = null;
      _retryWrite = false;
      _retryRead = true;
      _uncertain = true;
      _notice = widget.labels.uncertain;
    });
  }

  Future<void> _write(
    ({String? desiredKind, String idempotencyKey}) intent,
  ) async {
    if (!_canAct() || _request != null || !_writesAllowed(_summary)) return;
    final scope = widget.scope;
    final cancel = CancelToken();
    final wasUncertain = _uncertain;
    if (_intent?.idempotencyKey != intent.idempotencyKey) {
      _expiry?.cancel();
      _expiry = Timer(
        const Duration(minutes: 5),
        () => _expire(intent.idempotencyKey),
      );
    }
    setState(() {
      _request = cancel;
      _intent = intent;
      _notice = null;
    });
    try {
      final answer = await widget.setReaction(scope, intent, cancel);
      if (!_isCurrent(scope, cancel)) return;
      if (!_valid(answer, scope)) {
        throw const FormatException('Invalid reaction receipt');
      }
      _expiry?.cancel();
      setState(() {
        _request = null;
        _summary = answer; // no local increment/decrement, only server results
        _intent = null;
        _retryWrite = false;
        _retryRead = false;
        _uncertain = false;
      });
    } on Object catch (error) {
      if (!_isCurrent(scope, cancel)) return;
      final kind = error is PublicationReactionFailure ? error.kind : null;
      if (kind == PublicationReactionFailureKind.accessLost) {
        _retire();
        return;
      }
      final refreshFailed =
          kind == PublicationReactionFailureKind.refreshFailed;
      setState(() {
        _request = null;
        _uncertain = !refreshFailed && (wasUncertain || kind == null);
        _retryWrite =
            kind == null || kind == PublicationReactionFailureKind.retryable;
        _retryRead = !_retryWrite;
        if (!_retryWrite) {
          _intent = null;
          _expiry?.cancel();
        }
        _notice = refreshFailed
            ? widget.labels.refreshFailed
            : _uncertain
            ? widget.labels.uncertain
            : widget.labels.failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_wasVisible) return const SizedBox.shrink();
    if (_retired || !widget.sourceIsCurrent()) {
      return Text(widget.labels.unavailable);
    }
    final summary = _summary;
    final writable = _writesAllowed(summary);
    final busy = _request != null;
    final labels = widget.labels;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (summary != null)
          Wrap(
            spacing: 8,
            runSpacing: 2,
            children: [
              for (final kind in widget.kinds)
                if (writable || (summary.counts[kind.code] ?? 0) > 0)
                  _chip(kind, summary, writable, busy),
            ],
          ),
        if (busy) const LinearProgressIndicator(),
        if (_notice case final notice?) Text(notice),
        if (_retryWrite)
          TextButton(
            key: const Key('publication-reaction-retry-write'),
            onPressed: busy || !writable ? null : _retry,
            child: Text(labels.retry),
          )
        else if (_retryRead || (summary == null && !_uncertain))
          TextButton(
            key: const Key('publication-reaction-read'),
            onPressed: busy ? null : _read,
            child: Text(_retryRead ? labels.retry : labels.load),
          ),
      ],
    );
  }

  Widget _chip(
    PublicationReactionChoice kind,
    PublicationReactionSnapshot summary,
    bool writable,
    bool busy,
  ) {
    final count = summary.counts[kind.code] ?? 0;
    final readable = widget.labels.count(kind.label, count);
    final text = '${kind.glyph ?? kind.label} $count';
    if (!writable) {
      return Semantics(
        label: readable,
        excludeSemantics: true,
        child: Text(
          text,
          key: ValueKey('publication-reaction-count-${kind.code}'),
        ),
      );
    }
    final enabled = !busy && !_retryRead && !_retryWrite && !_uncertain;
    void choose() => unawaited(_select(kind.code));
    return Semantics(
      button: true,
      selected: summary.ownKind == kind.code,
      enabled: enabled,
      label: readable,
      onTap: enabled ? choose : null,
      excludeSemantics: true,
      child: Tooltip(
        message: readable,
        child: FilterChip(
          key: ValueKey('publication-reaction-action-${kind.code}'),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          selected: summary.ownKind == kind.code,
          onSelected: enabled ? (_) => choose() : null,
        ),
      ),
    );
  }
}

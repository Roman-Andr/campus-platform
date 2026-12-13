import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../application/chat_access.dart';
import '../application/chat_shared_pager.dart';
import '../data/chat_shared_api.dart';

/// A transient index; shared URLs are never launched or previewed here. The
/// only destination is the freshly verified original message in this chat.
class ChatSharedDialog extends ConsumerStatefulWidget {
  const ChatSharedDialog({
    required this.chatId,
    required this.owner,
    required this.contentChanges,
    super.key,
  });

  final String chatId;
  final Object owner;
  final Stream<void> contentChanges;

  @override
  ConsumerState<ChatSharedDialog> createState() => _ChatSharedDialogState();
}

class _ChatSharedDialogState extends ConsumerState<ChatSharedDialog> {
  final _query = TextEditingController();
  var _kind = ChatSharedKind.media;
  late ChatSharedPager _pager;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  CancelToken? _opening;
  bool _openingFailed = false;
  bool _submitted = false;
  bool _foreground = true;

  bool _ownsScope() =>
      mounted &&
      _foreground &&
      ref.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      identical(
        widget.owner,
        ref.read(authStorageProvider).current?.sessionIdentity,
      ) &&
      !ref.read(chatAccessProvider).containsKey(widget.chatId);

  ChatSharedPager _makePager() => ChatSharedPager(
    chatId: widget.chatId,
    kind: _kind,
    ownsScope: _ownsScope,
    read: (chatId, kind, query, cursor, cancel) => ref
        .read(chatSharedApiProvider)
        .page(chatId, kind, query, cursor, widget.owner, cancel),
  );

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _pager = _makePager();
    _changes = widget.contentChanges.listen((_) => _invalidate());
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        _invalidate();
      },
    );
    ref.listenManual(authStatusProvider, (_, _) {
      if (!_ownsScope()) _invalidate();
    });
    ref.listenManual(chatAccessProvider, (_, denied) {
      if (denied.containsKey(widget.chatId)) _invalidate();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_ownsScope() && !_submitted) _search();
    });
  }

  void _invalidate() {
    if (!mounted) return;
    _opening?.cancel();
    _opening = null;
    _pager.invalidate(notify: false);
    setState(() {
      _submitted = false;
      _openingFailed = false;
    });
  }

  void _search() {
    if (!_ownsScope() || ModalRoute.isCurrentOf(context) != true) return;
    _opening?.cancel();
    _opening = null;
    setState(() {
      _submitted = true;
      _openingFailed = false;
    });
    unawaited(_pager.search(_query.text));
  }

  void _select(ChatSharedKind kind) {
    if (kind == _kind || !_ownsScope()) return;
    _opening?.cancel();
    _opening = null;
    final previous = _pager;
    setState(() {
      _kind = kind;
      _query.clear();
      _pager = _makePager();
    });
    previous.dispose();
    _search();
  }

  Future<void> _open(ChatSharedItem item) async {
    if (!_ownsScope() ||
        _opening != null ||
        _pager.origin(item) == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final request = CancelToken();
    setState(() {
      _opening = request;
      _openingFailed = false;
    });
    bool current() =>
        _ownsScope() &&
        identical(_opening, request) &&
        !request.isCancelled &&
        _pager.origin(item) != null &&
        ModalRoute.isCurrentOf(context) == true;
    try {
      final source = await ref
          .read(chatSharedApiProvider)
          .isSourceVisible(item, widget.owner, request);
      if (!mounted || !current()) return;
      if (source) {
        Navigator.of(context).pop(item);
      } else {
        _markUnavailable();
      }
    } on Object {
      if (current()) _markUnavailable();
    } finally {
      if (mounted && identical(_opening, request)) {
        setState(() => _opening = null);
      }
    }
  }

  void _markUnavailable() {
    _pager.invalidate(notify: false);
    setState(() {
      _submitted = false;
      _openingFailed = true;
    });
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    _lifecycle.dispose();
    _opening?.cancel();
    _pager.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final canRead = _ownsScope();
    final media = MediaQuery.of(context);
    final keyboardOpen = media.viewInsets.bottom > 0;
    return AlertDialog(
      semanticLabel: l.chatSharedTitle,
      insetPadding: keyboardOpen
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
          : null,
      contentPadding: keyboardOpen
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 4)
          : null,
      actionsPadding: keyboardOpen
          ? const EdgeInsets.fromLTRB(16, 0, 16, 4)
          : null,
      content: SizedBox(
        width: CampusGeometry.readingWidth,
        height: math.min(460.0, media.size.height * 0.55),
        child: ListenableBuilder(
          listenable: _pager,
          builder: (context, _) => ListView(
            key: const Key('chat-shared-scroll'),
            children: [
              Semantics(
                header: true,
                child: Text(
                  l.chatSharedTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (canRead && _ownsScope()) ...[
                Wrap(
                  spacing: CampusSpace.xs,
                  children: [
                    for (final (kind, label) in [
                      (ChatSharedKind.media, l.chatSharedMedia),
                      (ChatSharedKind.links, l.chatSharedLinks),
                      (ChatSharedKind.files, l.chatSharedFiles),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _kind == kind,
                        onSelected: (_) => _select(kind),
                      ),
                  ],
                ),
                TextField(
                  controller: _query,
                  key: const Key('chat-shared-query'),
                  textInputAction: TextInputAction.search,
                  maxLength: 500,
                  onChanged: (_) => _invalidate(),
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    labelText: _kind == ChatSharedKind.files
                        ? l.chatSharedFileSearch
                        : l.chatSharedSearch,
                    counterText: '',
                    suffixIcon: IconButton(
                      tooltip: l.chatSharedSearch,
                      onPressed: _search,
                      icon: const Icon(Icons.search),
                    ),
                  ),
                ),
                ..._results(context),
              ] else
                Center(child: Text(l.chatSharedUnavailable)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.chatSharedClose),
        ),
      ],
    );
  }

  List<Widget> _results(BuildContext context) {
    final l = context.l10n;
    if (_pager.loading && _pager.items.isEmpty) {
      return const [Center(child: CircularProgressIndicator())];
    }
    final items = _pager.items;
    return [
      if (!_submitted || _pager.error != null)
        ListTile(
          title: Text(
            _openingFailed || _pager.error != null
                ? l.chatSharedUnavailable
                : l.chatSharedRefreshHint,
          ),
          trailing: IconButton(
            key: const Key('chat-shared-refresh'),
            tooltip: l.chatSharedSearch,
            onPressed: _search,
            icon: const Icon(Icons.refresh),
          ),
        )
      else if (items.isEmpty)
        Padding(
          padding: const EdgeInsets.all(CampusSpace.sm),
          child: Text(
            _pager.hasMore ? l.chatSharedEmptyWindow : l.chatSharedEmpty,
          ),
        ),
      for (final item in items)
        ListTile(
          key: ValueKey('chat-shared-${item.id}'),
          enabled: _opening == null,
          leading: Icon(switch (item.kind) {
            ChatSharedKind.media => Icons.photo_outlined,
            ChatSharedKind.links => Icons.link,
            ChatSharedKind.files => Icons.description_outlined,
          }),
          title: switch (item.kind) {
            ChatSharedKind.media => Text(
              l.chatSharedPhotos(item.photoIds.length),
            ),
            ChatSharedKind.links => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final label in item.linkLabels)
                  Text(
                    _inertLabel(label),
                    textDirection: TextDirection.ltr,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
            ChatSharedKind.files => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final document in item.documents) ...[
                  Text(
                    _inertLabel(document.name),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${document.mediaType} · ${l.chatDocumentBytes(document.sizeBytes)}',
                  ),
                ],
              ],
            ),
          },
          subtitle: Text(l.chatSharedOpenSource),
          trailing: const Icon(Icons.chevron_right),
          onTap: _opening == null ? () => unawaited(_open(item)) : null,
        ),
      if (_pager.hasMore)
        TextButton(
          key: const Key('chat-shared-more'),
          onPressed: _pager.loading || _opening != null
              ? null
              : () => unawaited(_pager.more()),
          child: Text(l.chatSharedMore),
        ),
      if (_pager.loading || _opening != null) const LinearProgressIndicator(),
    ];
  }

  /// Text-only, stripped of control/direction overrides and never linkified.
  String _inertLabel(String value) => String.fromCharCodes(
    value
        .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
        .runes
        .take(220),
  );
}

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/api/api_client.dart';

/// All shared results are private metadata, never attachment bodies or URLs.
enum ChatSharedKind { media, links, files }

/// A pointer to live chat history, never a signed URL or copied message body.
class ChatSharedItem {
  const ChatSharedItem({
    required this.id,
    required this.chatId,
    required this.messageId,
    required this.sequence,
    required this.kind,
    this.photoIds = const [],
    this.linkLabels = const [],
    this.documents = const [],
  });

  final String id;
  final String chatId;
  final String messageId;
  final int sequence;
  final ChatSharedKind kind;
  final List<String> photoIds;
  final List<String> linkLabels;
  final List<ChatDocumentOutput> documents;
}

class ChatSharedPage {
  const ChatSharedPage({required this.items, this.nextPage});

  final List<ChatSharedItem> items;
  final String? nextPage;
}

typedef ChatSharedReader = Future<ChatSharedPage> Function(
  String chatId,
  ChatSharedKind kind,
  String query,
  String? cursor,
  CancelToken cancel,
);

/// Ephemeral results for one chat, account session and section.
///
/// The route owns this model and supplies a live scope predicate tied to the
/// current authentication generation and visible chat membership. It calls
/// [invalidate] on account changes, access loss, or history mutations (edits
/// and deletions). A prior response or cursor does not survive invalidation.
class ChatSharedPager extends ChangeNotifier {
  ChatSharedPager({
    required this.chatId,
    required this.kind,
    required this.read,
    required this.ownsScope,
  });

  final String chatId;
  final ChatSharedKind kind;
  final ChatSharedReader read;
  final bool Function() ownsScope;

  String _query = '';
  List<ChatSharedItem> _items = const [];
  String? _nextPage;
  final _usedCursors = <String>{};
  int _generation = 0;
  bool _disposed = false;
  bool _loading = false;
  Object? _error;
  CancelToken? _request;

  bool get _visible => !_disposed && ownsScope();

  String get query => _query;
  List<ChatSharedItem> get items => _visible ? _items : const [];
  bool get loading => _visible && _loading;
  Object? get error => _visible ? _error : null;
  bool get hasMore => _visible && _nextPage != null;

  Future<void> search(String query) async {
    if (_disposed) return;
    invalidate(notify: false);
    _query = query.trim();
    await _load();
  }

  Future<void> more() async {
    final cursor = _nextPage;
    if (!_visible || _loading || cursor == null) return;
    if (!_usedCursors.add(cursor)) {
      invalidate();
      return;
    }
    await _load(cursor: cursor);
  }

  /// Remove all old data as soon as current visibility is uncertain.
  void invalidate({bool notify = true}) {
    if (_disposed) return;
    _generation++;
    _request?.cancel();
    _request = null;
    _items = const [];
    _nextPage = null;
    _usedCursors.clear();
    _loading = false;
    _error = null;
    if (notify) notifyListeners();
  }

  /// Never navigate from an item retained by an old widget or query. The
  /// destination must still reauthorize and resolve the exact message.
  ChatSharedItem? origin(ChatSharedItem item) {
    if (!_visible || !_items.contains(item)) return null;
    return item;
  }

  Future<void> _load({String? cursor}) async {
    if (!_visible) {
      if (!_disposed) invalidate();
      return;
    }
    final generation = _generation;
    final request = _request = CancelToken();
    _loading = true;
    _error = null;
    notifyListeners();
    bool current() =>
        _visible && generation == _generation && !request.isCancelled;
    // A listener may have invalidated the route during the loading notice.
    if (!current()) return;
    try {
      final page = await read(chatId, kind, _query, cursor, request);
      if (!current()) return;
      final scoped = page.items.every(
        (item) =>
            item.chatId == chatId &&
            item.kind == kind &&
            item.messageId.isNotEmpty &&
            item.sequence > 0 &&
            (switch (kind) {
              ChatSharedKind.media =>
                item.photoIds.isNotEmpty &&
                    item.linkLabels.isEmpty &&
                    item.documents.isEmpty,
              ChatSharedKind.links =>
                item.linkLabels.isNotEmpty &&
                    item.photoIds.isEmpty &&
                    item.documents.isEmpty,
              ChatSharedKind.files =>
                item.documents.isNotEmpty &&
                    item.photoIds.isEmpty &&
                    item.linkLabels.isEmpty,
            }),
      );
      final next = page.nextPage;
      if (!scoped || (next != null && _usedCursors.contains(next))) {
        throw StateError('Unscoped item or repeated cursor');
      }
      final ids = <String>{};
      _items = List.unmodifiable([
        for (final item in [..._items, ...page.items])
          if (ids.add(item.id)) item,
      ]);
      _nextPage = next;
    } on Object catch (error) {
      if (!current()) return;
      // Preserving old rows could disclose them after a 404/leave event. A
      // retry starts a fresh query instead of trusting the old cursor.
      _items = const [];
      _nextPage = null;
      _usedCursors.clear();
      _error = error;
    } finally {
      if (current()) {
        _request = null;
        _loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    invalidate(notify: false);
    _disposed = true;
    super.dispose();
  }
}

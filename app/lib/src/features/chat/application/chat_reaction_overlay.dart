import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/api/mutation_keys.dart';

enum ChatReactionChoice { like, love, laugh, wow, sad }

typedef ChatReactionCount = ({ChatReactionChoice choice, int count});

class ChatReactionSummary {
  const ChatReactionSummary({required this.counts, this.own});

  final List<ChatReactionCount> counts;
  final ChatReactionChoice? own;
}

abstract interface class ChatReactionsApi {
  Future<Map<String, ChatReactionSummary>> list(
    String chatId,
    List<String> messageIds,
    Object session,
    CancelToken cancel,
  );

  Future<void> set(
    String chatId,
    String messageId,
    ChatReactionChoice? choice,
    String key,
    Object session,
    CancelToken cancel,
  );
}

/// Ephemeral reaction counts for mounted rows. They never enter message history.
class ChatReactionOverlay extends ChangeNotifier {
  ChatReactionOverlay({
    required this.chatId,
    required this._api,
    required this._currentSession,
  });

  final String chatId;
  final ChatReactionsApi _api;
  final Object? Function() _currentSession;
  final _rows = <String, int>{};
  final _pending = <String>{};
  final _summaries = <String, ChatReactionSummary>{};
  final _keys = <String, MutationKeys>{};
  final _busy = <String, CancelToken>{};
  Object? _session;
  CancelToken? _reader;
  bool _scheduled = false;
  bool _disposed = false;
  int _generation = 0;

  bool _owns(Object? session) =>
      !_disposed &&
      session != null &&
      identical(session, _session) &&
      identical(session, _currentSession());

  ChatReactionSummary? summary(String id) =>
      _owns(_session) ? _summaries[id] : null;

  bool busy(String id) => _owns(_session) && _busy.containsKey(id);

  void setSession(Object? session) {
    if (_disposed || identical(_session, session)) return;
    _session = session;
    _cancelFlights();
    _pending.clear();
    _summaries.clear();
    _keys.clear();
    _busy.clear();
    for (final id in _rows.keys) {
      _rows[id] = ++_generation;
    }
    refresh();
    notifyListeners();
  }

  void mount(String id) {
    if (_disposed || _rows.containsKey(id)) return;
    _rows[id] = ++_generation;
    if (!_busy.containsKey(id)) _pending.add(id);
    _schedule();
  }

  void unmount(String id) {
    _rows.remove(id);
    _pending.remove(id);
    _summaries.remove(id);
    if (!_busy.containsKey(id)) _keys.remove(id);
  }

  void refresh() {
    if (!_owns(_session)) return;
    _pending.addAll(_rows.keys.where((id) => !_busy.containsKey(id)));
    _schedule();
  }

  Future<bool> choose(String id, ChatReactionChoice? choice) async {
    final session = _session;
    if (!_owns(session) || !_rows.containsKey(id) || _busy.containsKey(id)) {
      return false;
    }
    final flight = CancelToken();
    _busy[id] = flight;
    _pending.remove(id);
    final revision = ++_generation;
    _rows[id] = revision;
    final intent = choice?.name ?? 'remove';
    final keys = _keys.putIfAbsent(id, MutationKeys.new);
    notifyListeners();
    try {
      await _api.set(chatId, id, choice, keys.of(intent), session!, flight);
      if (!_owns(session) || _rows[id] != revision) return false;
      keys.done(intent);
      return true;
    } on Object {
      return false;
    } finally {
      if (_owns(session) && identical(_busy[id], flight)) {
        _busy.remove(id);
        if (_rows.containsKey(id)) {
          _pending.add(id);
          _schedule();
        } else {
          _keys.remove(id);
        }
        notifyListeners();
      }
    }
  }

  void _schedule() {
    if (_scheduled || _reader != null || !_owns(_session) || _pending.isEmpty) {
      return;
    }
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      unawaited(_read());
    });
  }

  Future<void> _read() async {
    final session = _session;
    if (_reader != null || !_owns(session)) return;
    final batch = <String, int>{
      for (final id in _pending.take(40))
        if (_rows[id] case final int revision) id: revision,
    };
    if (batch.isEmpty) return;
    _pending.removeAll(batch.keys);
    final reader = CancelToken();
    _reader = reader;
    try {
      Map<String, ChatReactionSummary> result;
      try {
        result = await _api.list(chatId, batch.keys.toList(), session!, reader);
      } on Object {
        // A failed authorization check and an unavailable transport both fail
        // closed instead of keeping previously visible counts on screen.
        result = const {};
      }
      if (!identical(reader, _reader) || !_owns(session)) return;
      for (final MapEntry(key: id, value: revision) in batch.entries) {
        if (_rows[id] != revision || _busy.containsKey(id)) continue;
        if (result[id] case final ChatReactionSummary summary) {
          _summaries[id] = summary;
        } else {
          _summaries.remove(id);
        }
      }
      notifyListeners();
    } finally {
      if (identical(_reader, reader)) {
        _reader = null;
        _schedule();
      }
    }
  }

  void _cancelFlights() {
    _reader?.cancel();
    _reader = null;
    for (final flight in _busy.values) {
      flight.cancel();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _session = null;
    _cancelFlights();
    _rows.clear();
    _pending.clear();
    _summaries.clear();
    _keys.clear();
    _busy.clear();
    super.dispose();
  }
}

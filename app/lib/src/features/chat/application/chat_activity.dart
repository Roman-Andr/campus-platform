import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../data/chat_api.dart';
import '../data/chat_store.dart';
import 'chat_access.dart';
import 'chat_config.dart';
import 'chats.dart';

// An attempted read survives navigating away and back in the same session.
final _readAttemptsProvider = Provider<Map<String, _ReadAttempt>>((ref) {
  ref.watch(authStatusProvider.select((status) => status.value));
  return {};
});

final chatActivityProvider = Provider.autoDispose.family<ChatActivity, String>((
  ref,
  chatId,
) {
  final api = ref.watch(chatApiProvider);
  final config = ref.watch(chatConfigProvider);
  final store = ref.watch(chatStoreProvider);
  final storage = ref.watch(authStorageProvider);
  final authenticated =
      ref.watch(authStatusProvider.select((status) => status.value)) ==
      AuthenticationStatus.authenticated;
  final activity = ChatActivity._(
    authenticated && ref.read(networkStatusProvider),
    ref.watch(_readAttemptsProvider),
    api: api,
    chatId: chatId,
    config: config,
    beginRead: store.beginDialogRequest,
    onRead: (receipt, revision) async {
      final owner = await storage.cacheNamespace();
      if (!ref.mounted || ref.read(chatAccessProvider).containsKey(chatId)) {
        return;
      }
      await store.applyReadReceipt(owner, receipt, revision: revision);
      if (!ref.mounted) return;
      ref.invalidate(chatProvider(chatId));
      if (ref.read(chatDialogsProvider.exists)) {
        unawaited(ref.read(chatDialogsProvider.notifier).syncReadState(chatId));
      }
    },
    onDenied: (error) {
      if (ref.mounted) {
        unawaited(
          ref.read(chatAccessProvider.notifier).revoke(chatId, reason: error),
        );
      }
    },
    onMissingReadTarget: () {
      if (ref.mounted) ref.invalidate(chatProvider(chatId));
    },
  );
  ref.listen(networkStatusProvider, (_, online) {
    activity.setOnline(authenticated && online);
  });
  ref.onDispose(activity.dispose);
  return activity;
});

typedef _ReadAttempt = ({
  String throughId,
  int sequence,
  String key,
  int revision,
});
typedef _Heartbeat = ({bool typing, String key});

/// Coordinates activity for a visible chat and keeps each retry tied to its
/// original request. Presence calls are serialized so a close follows any
/// heartbeat that was already in flight.
class ChatActivity extends ChangeNotifier {
  ChatActivity._(
    this._online,
    this._readAttempts, {
    required this.api,
    required this.chatId,
    required this.config,
    required this.beginRead,
    required this.onRead,
    required this.onDenied,
    required this.onMissingReadTarget,
  });

  final ChatApi api;
  final String chatId;
  final ChatConfig config;
  final int Function() beginRead;
  final Future<void> Function(ReadReceiptOutput, int) onRead;
  final void Function(Object) onDenied;
  final VoidCallback onMissingReadTarget;

  bool _online;
  bool _visible = false;
  bool _disposed = false;
  bool _realtime = true;
  bool _typing = false;
  bool _opening = false;
  bool _closePending = false;
  bool _presenceBusy = false;
  bool _presenceDirty = false;
  bool _polling = false;
  bool _pollAgain = false;
  int _presenceEpoch = 0;
  Timer? _heartbeatTimer;
  Timer? _typingTimer;
  Timer? _pollTimer;
  _Heartbeat? _beat;
  Duration? _heartbeatInterval;

  bool _peerTyping = false;
  bool get peerTyping => _peerTyping;

  int _cursor = 0;
  MessageOutput? _seen;
  final Map<String, _ReadAttempt> _readAttempts;
  bool _reading = false;
  Object? _readError;
  Object? get readError => _readError;

  bool get _active => !_disposed && _visible && _online;

  void setVisible(bool visible) {
    if (_disposed || visible == _visible) return;
    _visible = visible;
    if (visible) {
      if (_online) _startPresence();
      unawaited(_sendRead());
    } else {
      _stopPresence(close: true);
    }
  }

  void setOnline(bool online) {
    if (_disposed || _online == online) return;
    _online = online;
    if (!online) {
      _stopPresence(close: false);
    } else if (_visible) {
      _startPresence();
      reconnectRead();
    }
  }

  void setRealtime(bool connected) {
    if (_disposed || _realtime == connected) return;
    _realtime = connected;
    if (connected) {
      presenceWakeup();
      reconnectRead();
    } else {
      _typingTimer?.cancel();
      _setTyping(false);
      _clearPeerTyping();
    }
  }

  void reconnectRead() {
    if (_readError case final error?
        when ApiFailure.from(error) is NetworkFailure) {
      retryRead();
    }
  }

  /// Called after the viewport shows the latest incoming message.
  void viewed(int cursor, MessageOutput? through) {
    if (!_active) return;
    if (cursor > _cursor) _cursor = cursor;
    if (through != null && through.sequence > (_seen?.sequence ?? _cursor)) {
      _seen = through;
    }
    unawaited(_sendRead());
  }

  void retryRead() {
    _readError = null;
    if (!_disposed) notifyListeners();
    unawaited(_sendRead());
  }

  Future<void> _sendRead() async {
    if (!_active || _reading || _readError != null) return;
    final pending = _readAttempts[chatId];
    if (pending != null && pending.sequence <= _cursor) {
      _readAttempts.remove(chatId);
    }
    final through = _seen;
    final attempt =
        _readAttempts[chatId] ??
        (through == null || through.sequence <= _cursor
            ? null
            : (
                throughId: through.id,
                sequence: through.sequence,
                key: const Uuid().v7(),
                revision: beginRead(),
              ));
    if (attempt == null) return;
    _readAttempts[chatId] = attempt;
    _reading = true;
    try {
      final receipt = await api.markRead(
        chatId,
        throughId: attempt.throughId,
        idempotencyKey: attempt.key,
      );
      if (_disposed) return;
      if (receipt.lastReadSequence > _cursor) {
        _cursor = receipt.lastReadSequence;
      }
      _readAttempts.remove(chatId);
      await onRead(receipt, attempt.revision);
    } on Object catch (error) {
      if (_disposed) return;
      if (ApiFailure.from(error) case ProblemFailure(status: 404)) {
        // A missing target and a revoked dialog deliberately have the same
        // response. Let the dialog read check membership separately.
        _readAttempts.remove(chatId);
        if (_seen?.id == attempt.throughId) _seen = null;
        onMissingReadTarget();
      } else if (chatAccessDenied(error, membershipCheck: true)) {
        _readAttempts.remove(chatId);
        onDenied(error);
      }
      _readError = error;
      notifyListeners();
    } finally {
      _reading = false;
    }
    if (_active && _readError == null && (_seen?.sequence ?? 0) > _cursor) {
      unawaited(_sendRead());
    }
  }

  void compositionChanged(String text) {
    if (!_active || !_realtime) return;
    _typingTimer?.cancel();
    _setTyping(text.trim().isNotEmpty);
    if (_typing) {
      _typingTimer = Timer(config.typingIdle, () => _setTyping(false));
    }
  }

  void _setTyping(bool typing) {
    if (_typing == typing) return;
    _typing = typing;
    _requestHeartbeat();
  }

  void _startPresence() {
    _requestHeartbeat();
    presenceWakeup();
  }

  void _stopPresence({required bool close}) {
    _heartbeatTimer?.cancel();
    _typingTimer?.cancel();
    _typing = false;
    if (close) _beat = null;
    _presenceDirty = false;
    _clearPeerTyping();
    if (close && _opening) {
      _closePending = true;
      unawaited(_flushPresence());
    }
  }

  void _requestHeartbeat() {
    if (!_active) return;
    _heartbeatTimer?.cancel();
    _presenceDirty = true;
    unawaited(_flushPresence());
  }

  Future<void> _flushPresence() async {
    if (_presenceBusy) return;
    _presenceBusy = true;
    try {
      while (_closePending || (_active && _presenceDirty)) {
        if (_closePending) {
          _closePending = false;
          _opening = false;
          try {
            if (_online) await api.closePresence(chatId);
          } on Object {
            // The server's TTL also closes lost sessions.
          }
          continue;
        }
        _presenceDirty = false;
        final beat = _beat?.typing == _typing
            ? _beat!
            : (typing: _typing, key: const Uuid().v7());
        _beat = beat;
        _opening = true;
        Duration? typingRemaining;
        try {
          final response = await api.heartbeat(
            chatId,
            typing: beat.typing,
            idempotencyKey: beat.key,
          );
          _heartbeatInterval = Duration(
            seconds: response.heartbeatIntervalSeconds,
          );
          typingRemaining = response.typingExpiresAt?.difference(clock.now());
          if (identical(_beat, beat)) _beat = null;
        } on Object catch (error) {
          if (_active && chatAccessDenied(error, membershipCheck: true)) {
            onDenied(error);
            setVisible(false);
          }
          if (ApiFailure.from(error) is! NetworkFailure &&
              identical(_beat, beat)) {
            _beat = null;
          }
        }
        if (!_active || _presenceDirty || _closePending) continue;
        var delay = _heartbeatInterval ?? config.typingPoll;
        if (_typing) {
          // Refresh typing within its own TTL, which can be shorter than
          // the open-chat interval. A replay may contain a past expiration.
          final next = typingRemaining == null
              ? config.typingPoll
              : typingRemaining.isNegative
              ? Duration.zero
              : typingRemaining ~/ 2;
          if (next < delay) delay = next;
        }
        _heartbeatTimer = Timer(delay, _requestHeartbeat);
      }
    } finally {
      _presenceBusy = false;
    }
  }

  void _clearPeerTyping() {
    _presenceEpoch++;
    _pollAgain = false;
    _pollTimer?.cancel();
    _showTyping(false);
  }

  void _showTyping(bool typing) {
    if (_disposed || _peerTyping == typing) return;
    _peerTyping = typing;
    notifyListeners();
  }

  void presenceWakeup() {
    if (!_active || !_realtime) return;
    _pollTimer?.cancel();
    if (_polling) {
      _pollAgain = true;
      return;
    }
    unawaited(_pollPresence());
  }

  Future<void> _pollPresence() async {
    _polling = true;
    final epoch = _presenceEpoch;
    try {
      final presence = await api.readPresence(chatId);
      if (epoch != _presenceEpoch) return;
      _heartbeatInterval ??= Duration(
        seconds: presence.heartbeatIntervalSeconds,
      );
      _showTyping(presence.items.any((item) => item.typing));
    } on Object catch (error) {
      if (epoch != _presenceEpoch) return;
      _showTyping(false);
      if (chatAccessDenied(error, membershipCheck: true)) {
        onDenied(error);
        setVisible(false);
      }
    } finally {
      _polling = false;
      if (_active && _realtime) {
        if (_pollAgain) {
          _pollAgain = false;
          presenceWakeup();
        } else if (_peerTyping) {
          _pollTimer = Timer(config.typingPoll, presenceWakeup);
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPresence(close: false);
    super.dispose();
  }
}

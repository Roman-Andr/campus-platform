import 'dart:async';

/// Transient local asset identity. No paths, URLs, credentials, or payloads.
typedef VoiceParent = ({String chatId, String messageId, String attachmentId});

/// Mint a new object for each exact authenticated account epoch + ordinary chat
/// entry. Resuming an existing route never re-arms a previous play gesture.
final class VoicePlaybackScope {
  VoicePlaybackScope({required this.account, required this.chatId});

  final Object account;
  final String chatId;
}

enum VoiceWireProfile { canonicalPcm16leMono16000, unsupported }

enum VoicePlaybackState { idle, loading, playing, paused, ended, unavailable }

/// The fetch/player ports MUST observe synchronous revocation before effects,
/// then complete bounded async cleanup. No durable storage or background fetch.
final class VoicePlaybackCancellation {
  final _done = Completer<void>();

  bool get revoked => _done.isCompleted;
  Future<void> get whenRevoked => _done.future;

  void revoke() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// Only fully authenticated, parent-authorized, measured/validated transport
/// may create this lease. The controller never reads or parses user bytes.
abstract interface class VoicePlaybackAsset {
  VoiceParent get parent;
  VoiceWireProfile get profile;
  int get sampleCount;
  int get measuredPayloadBytes;
  int get measuredEnvelopeBytes;

  /// Opens paused, using this lease only, without another fetch or a file path.
  Future<VoicePlaybackPlayer> open(VoicePlaybackCancellation cancel);

  /// Idempotently disables use (synchronously, without throwing).
  void revoke();

  /// Completes only once the asset/payload is no longer owned.
  Future<void> close();
}

abstract interface class VoicePlaybackPlayer {
  /// End notifications echo the opaque instance passed to the matching play.
  /// A stream error is a terminal native failure for this exact lease.
  Stream<Object> get ended;

  Future<void> play(Object episode, VoicePlaybackCancellation cancel);
  Future<void> pause(VoicePlaybackCancellation cancel);
  Future<void> seekSample(int index, VoicePlaybackCancellation cancel);

  /// Idempotently stops effects now (even if play/open had not yet completed).
  void revoke();

  /// Completes only after player/decoder resources and buffers are released.
  Future<void> close();
}

typedef FetchVoicePlayback = Future<VoicePlaybackAsset> Function(
  VoicePlaybackScope scope,
  VoiceParent parent,
  VoicePlaybackCancellation cancel,
);
typedef ScheduleVoiceExpiry = void Function() Function(
  Duration duration,
  void Function() fire,
);

/// A pure Dart local playback capability; not a widget or transport.
/// Scope always comes from a currently authorized chat host, not a UI URL.
final class VoicePlaybackController {
  factory VoicePlaybackController({
    required FetchVoicePlayback fetch,
    required bool Function(VoicePlaybackScope, VoiceParent) canRead,
    ScheduleVoiceExpiry? scheduleExpiry,
  }) => VoicePlaybackController._(fetch, canRead, scheduleExpiry ?? _timer);

  VoicePlaybackController._(this._fetch, this._canRead, this._scheduleExpiry);

  static const sampleRate = 16_000;
  static const maxSamples = sampleRate * 60;
  static const sampleBytes = 2;
  static const maxPayloadBytes = maxSamples * sampleBytes;
  static const canonicalHeaderBytes = 44;
  static const maxEnvelopeBytes = maxPayloadBytes + canonicalHeaderBytes;
  static const holdLimit = Duration(seconds: 90);

  final FetchVoicePlayback _fetch;
  final bool Function(VoicePlaybackScope, VoiceParent) _canRead;
  final ScheduleVoiceExpiry _scheduleExpiry;
  final _states = StreamController<VoicePlaybackState>.broadcast();

  VoicePlaybackScope? _scope;
  _PlaybackRun? _run;
  bool _foreground = false;
  bool _disposed = false;
  bool _cleanupFailed = false;
  Future<void> _draining = Future.value();
  VoicePlaybackState _state = VoicePlaybackState.idle;

  VoicePlaybackState get state => _state;
  Stream<VoicePlaybackState> get states => _states.stream;

  void bind(VoicePlaybackScope? scope) {
    if (_disposed || identical(_scope, scope)) return;
    _scope = scope;
    _retire(VoicePlaybackState.idle);
  }

  void setForeground(bool active) {
    if (_disposed || _foreground == active) return;
    _foreground = active;
    if (!active) _retire(VoicePlaybackState.idle);
  }

  /// Call synchronously when membership/individual message visibility changes.
  void recheckAccess() {
    final run = _run;
    if (run != null && !_eligible(run.scope, run.parent)) {
      _retire(VoicePlaybackState.idle);
    }
  }

  void release(VoicePlaybackScope scope, VoiceParent parent) {
    final run = _run;
    if (run != null && identical(run.scope, scope) && run.parent == parent) {
      _retire(VoicePlaybackState.idle);
    }
  }

  /// Only an explicit play gesture may start an authenticated fetch/open/play.
  Future<bool> play(VoicePlaybackScope scope, VoiceParent parent) {
    if (!_eligible(scope, parent)) {
      recheckAccess();
      return Future.value(false);
    }
    final current = _run;
    if (current != null &&
        identical(current.scope, scope) &&
        current.parent == parent) {
      if (current.work != null || current.player == null) {
        return Future.value(false);
      }
      if (_state == VoicePlaybackState.playing) return Future.value(true);
      return _pending(current, () => _playCurrent(current));
    }
    _retire(VoicePlaybackState.idle);
    final predecessor = _draining;
    final run = _PlaybackRun(scope, parent);
    _run = run;
    _set(VoicePlaybackState.loading);
    return _pending(run, () => _loadAndPlay(run, predecessor));
  }

  Future<bool> pause(VoicePlaybackScope scope, VoiceParent parent) {
    final run = _current(scope, parent);
    if (run == null ||
        run.work != null ||
        _state != VoicePlaybackState.playing) {
      return Future.value(false);
    }
    return _pending(run, () async {
      run.episode = null;
      await run.player!.pause(run.cancel);
      if (!_stillCurrent(run)) return false;
      _set(VoicePlaybackState.paused);
      return true;
    });
  }

  /// Applies only to an already-open paused/ended player, never auto-fetches or plays.
  Future<bool> seekSample(
    VoicePlaybackScope scope,
    VoiceParent parent,
    int sample,
  ) {
    final run = _current(scope, parent);
    if (run == null ||
        run.work != null ||
        (_state != VoicePlaybackState.paused &&
            _state != VoicePlaybackState.ended) ||
        sample < 0 ||
        sample >= (run.asset?.sampleCount ?? 0)) {
      return Future.value(false);
    }
    return _pending(run, () async {
      await run.player!.seekSample(sample, run.cancel);
      if (!_stillCurrent(run)) return false;
      _set(VoicePlaybackState.paused);
      return true;
    });
  }

  Future<void> dispose() async {
    if (_disposed) {
      await _draining;
      return;
    }
    _disposed = true;
    _scope = null;
    _foreground = false;
    _retire(VoicePlaybackState.idle);
    await _draining;
    unawaited(_states.close());
  }

  bool _eligible(VoicePlaybackScope scope, VoiceParent parent) =>
      !_disposed &&
      !_cleanupFailed &&
      _foreground &&
      identical(_scope, scope) &&
      parent.chatId.isNotEmpty &&
      parent.chatId == scope.chatId &&
      parent.messageId.isNotEmpty &&
      parent.attachmentId.isNotEmpty &&
      _canRead(scope, parent);

  _PlaybackRun? _current(VoicePlaybackScope scope, VoiceParent parent) {
    final run = _run;
    if (run == null ||
        !identical(run.scope, scope) ||
        run.parent != parent ||
        !_stillCurrent(run)) {
      return null;
    }
    return run;
  }

  bool _stillCurrent(_PlaybackRun run) {
    if (!identical(_run, run) || run.cancel.revoked) return false;
    if (!_eligible(run.scope, run.parent)) {
      _retire(
        _cleanupFailed
            ? VoicePlaybackState.unavailable
            : VoicePlaybackState.idle,
      );
      return false;
    }
    return true;
  }

  Future<bool> _loadAndPlay(_PlaybackRun run, Future<void> predecessor) async {
    // A new gesture cannot retain a second asset before the previous one drains.
    await predecessor;
    if (!_stillCurrent(run)) return false;
    final asset = await _fetch(run.scope, run.parent, run.cancel);
    run.asset = asset;
    if (!_stillCurrent(run)) {
      _revoke(asset.revoke);
      return false;
    }
    if (!_valid(asset, run.parent)) {
      _retire(VoicePlaybackState.unavailable);
      return false;
    }
    run.cancelExpiry = _scheduleExpiry(holdLimit, () {
      if (identical(_run, run)) _retire(VoicePlaybackState.idle);
    });
    if (!_stillCurrent(run)) return false;
    final player = await asset.open(run.cancel);
    run.player = player;
    if (!_stillCurrent(run)) {
      _revoke(player.revoke);
      return false;
    }
    run.listenForEnd(
      player.ended,
      (episode) {
        if (_stillCurrent(run) && identical(run.episode, episode)) {
          run.episode = null;
          _set(VoicePlaybackState.ended);
        }
      },
      (Object _, StackTrace _) {
        if (_stillCurrent(run)) _retire(VoicePlaybackState.unavailable);
      },
    );
    return _playCurrent(run);
  }

  Future<bool> _playCurrent(_PlaybackRun run) async {
    final player = run.player!;
    if (!_stillCurrent(run)) return false;
    if (_state == VoicePlaybackState.ended) {
      await player.seekSample(0, run.cancel);
      if (!_stillCurrent(run)) return false;
    }
    final episode = Object();
    run.episode = episode;
    await player.play(episode, run.cancel);
    if (!_stillCurrent(run)) return false;
    // Very short clips can end before the native start reply arrives.
    if (identical(run.episode, episode)) _set(VoicePlaybackState.playing);
    return true;
  }

  static bool _valid(VoicePlaybackAsset asset, VoiceParent expected) {
    final count = asset.sampleCount;
    final payload = asset.measuredPayloadBytes;
    final total = asset.measuredEnvelopeBytes;
    return asset.parent == expected &&
        asset.profile == VoiceWireProfile.canonicalPcm16leMono16000 &&
        count >= 1 &&
        count <= maxSamples &&
        payload >= sampleBytes &&
        payload <= maxPayloadBytes &&
        payload.isEven &&
        payload == count * sampleBytes &&
        total == payload + canonicalHeaderBytes &&
        total <= maxEnvelopeBytes;
  }

  Future<bool> _pending(_PlaybackRun run, Future<bool> Function() command) {
    // Register before the command executes, including when a fake completes
    // synchronously or a port calls back into the controller during a command.
    final pending =
        Future<bool>.microtask(() {
          if (!_stillCurrent(run)) return false;
          return command();
        }).then(
          (value) => value,
          onError: (Object _, StackTrace _) {
            if (identical(_run, run)) _retire(VoicePlaybackState.unavailable);
            return false;
          },
        );
    run.work = pending;
    unawaited(
      pending.then((_) {
        if (identical(run.work, pending)) run.work = null;
      }),
    );
    return pending;
  }

  void _retire(VoicePlaybackState next) {
    final run = _run;
    _run = null;
    if (run != null) {
      final work = run.work;
      // Remove authority before notifying any port. No new lease until old one drains.
      final previous = _draining;
      final retired = Completer<void>();
      _draining = retired.future;
      run.episode = null;
      run.cancel.revoke();
      if (run.cancelExpiry case final cancelExpiry?) _revoke(cancelExpiry);
      if (run.player case final player?) _revoke(player.revoke);
      if (run.asset case final asset?) _revoke(asset.revoke);
      unawaited(
        previous.then((_) async {
          await work;
          // Do not let a subscription's async cancellation delay the native
          // release command. Authority was already revoked synchronously.
          final player = run.player;
          await Future.wait([
            _close(run.cancelEnded),
            if (player != null) _close(player.close),
          ]);
          if (run.asset case final asset?) await _close(asset.close);
          retired.complete();
        }),
      );
    }
    _set(_cleanupFailed ? VoicePlaybackState.unavailable : next);
  }

  void _revoke(void Function() revoke) {
    try {
      revoke();
    } on Object {
      _cleanupFailed = true;
    }
  }

  Future<void> _close(Future<void> Function() close) async {
    try {
      await close();
    } on Object {
      _cleanupFailed = true;
      _set(VoicePlaybackState.unavailable);
    }
  }

  void _set(VoicePlaybackState next) {
    if (_state == next) return;
    _state = next;
    if (!_disposed) _states.add(next);
  }

  static void Function() _timer(Duration delay, void Function() fire) {
    final timer = Timer(delay, fire);
    return timer.cancel;
  }
}

final class _PlaybackRun {
  _PlaybackRun(this.scope, this.parent);

  final VoicePlaybackScope scope;
  final VoiceParent parent;
  final cancel = VoicePlaybackCancellation();
  VoicePlaybackAsset? asset;
  VoicePlaybackPlayer? player;
  StreamSubscription<Object>? _ended;
  Object? episode;
  Future<bool>? work;
  void Function()? cancelExpiry;

  void listenForEnd(
    Stream<Object> events,
    void Function(Object) onEnd,
    void Function(Object, StackTrace) onError,
  ) {
    _ended = events.listen(onEnd, onError: onError);
  }

  Future<void> cancelEnded() async {
    try {
      await _ended?.cancel();
    } finally {
      _ended = null;
    }
  }
}

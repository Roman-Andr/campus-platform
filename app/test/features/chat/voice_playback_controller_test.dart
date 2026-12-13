import 'dart:async';

import 'package:campus/src/features/chat/application/voice_playback_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _parent = (chatId: 'chat', messageId: 'parent', attachmentId: 'voice');
const _other = (
  chatId: 'chat',
  messageId: 'new-parent',
  attachmentId: 'new-voice',
);

Future<void> _turn() => Future<void>.delayed(Duration.zero);

final class _Fixture {
  _Fixture() {
    controller = VoicePlaybackController(
      fetch: (scope, parent, cancel) {
        fetches.add((scope: scope, parent: parent, cancel: cancel));
        return fetchGate?.future ?? Future.value(next);
      },
      canRead: (_, _) => allowed,
      scheduleExpiry: (duration, fire) {
        expect(duration, VoicePlaybackController.holdLimit);
        expiry = fire;
        return () => expiryCancelled = true;
      },
    );
    controller.bind(scope);
    controller.setForeground(true);
  }

  final scope = VoicePlaybackScope(account: Object(), chatId: 'chat');
  final fetches =
      <
        ({
          VoicePlaybackScope scope,
          VoiceParent parent,
          VoicePlaybackCancellation cancel,
        })
      >[];
  late final VoicePlaybackController controller;
  _Asset next = _Asset();
  Completer<VoicePlaybackAsset>? fetchGate;
  bool allowed = true;
  bool expiryCancelled = false;
  void Function()? expiry;
}

final class _Asset implements VoicePlaybackAsset {
  _Asset({
    this.parent = _parent,
    this.profile = VoiceWireProfile.canonicalPcm16leMono16000,
    this.sampleCount = 4,
    this.measuredPayloadBytes = 8,
    this.measuredEnvelopeBytes = 52,
  });

  @override
  final VoiceParent parent;
  @override
  final VoiceWireProfile profile;
  @override
  final int sampleCount;
  @override
  final int measuredPayloadBytes;
  @override
  final int measuredEnvelopeBytes;

  final player = _Player();
  Completer<VoicePlaybackPlayer>? openGate;
  Completer<void>? closeGate;
  bool failClose = false;
  int opens = 0;
  int revokes = 0;
  int closes = 0;

  @override
  Future<VoicePlaybackPlayer> open(VoicePlaybackCancellation cancel) async {
    expect(cancel.revoked, isFalse);
    opens++;
    return await openGate?.future ?? player;
  }

  @override
  void revoke() => revokes++;

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw StateError('fake cleanup failure');
    await closeGate?.future;
  }
}

final class _Player implements VoicePlaybackPlayer {
  final _ended = StreamController<Object>.broadcast(sync: true);
  final seeks = <int>[];
  Completer<void>? playGate;
  Object? currentEpisode;
  int effects = 0;
  int pauses = 0;
  int revokes = 0;
  int closes = 0;

  @override
  Stream<Object> get ended => _ended.stream;

  void end([Object? episode]) => _ended.add(episode ?? currentEpisode!);

  void fail() => _ended.addError(StateError('synthetic audio failure'));

  @override
  Future<void> play(Object episode, VoicePlaybackCancellation cancel) async {
    await playGate?.future;
    if (!cancel.revoked) {
      currentEpisode = episode;
      effects++;
    }
  }

  @override
  Future<void> pause(VoicePlaybackCancellation cancel) async {
    expect(cancel.revoked, isFalse);
    pauses++;
  }

  @override
  Future<void> seekSample(int index, VoicePlaybackCancellation cancel) async {
    expect(cancel.revoked, isFalse);
    seeks.add(index);
  }

  @override
  void revoke() => revokes++;

  @override
  Future<void> close() async {
    closes++;
    await _ended.close();
  }
}

void main() {
  test(
    'native failure ends the exact active lease and revokes its asset',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      expect(await f.controller.play(f.scope, _parent), isTrue);
      f.next.player.fail();
      await _turn();
      expect(f.controller.state, VoicePlaybackState.unavailable);
      expect(f.next.player.revokes, greaterThanOrEqualTo(1));
      expect(f.next.closes, 1);
      expect(f.fetches.length, 1);
    },
  );

  test('nothing loads without a gesture and maximum measured canonical payload is accepted', () async {
    final f = _Fixture();
    addTearDown(f.controller.dispose);
    f.next = _Asset(
      sampleCount: 960000,
      measuredPayloadBytes: 1920000,
      measuredEnvelopeBytes: 1920044,
    );
    expect(f.fetches, isEmpty);
    expect(await f.controller.play(f.scope, _parent), isTrue);
    expect(f.fetches.single.scope, same(f.scope));
    expect(f.fetches.single.parent, _parent);
    expect(f.next.opens, 1);
    expect(f.next.player.effects, 1);
    expect(f.controller.state, VoicePlaybackState.playing);
  });

  test(
    'measured length, profile and exact parent gate decoder creation',
    () async {
      for (final asset in [
        _Asset(
          sampleCount: 0,
          measuredPayloadBytes: 0,
          measuredEnvelopeBytes: 44,
        ),
        _Asset(measuredPayloadBytes: 7, measuredEnvelopeBytes: 51),
        _Asset(measuredPayloadBytes: 10, measuredEnvelopeBytes: 54),
        _Asset(measuredEnvelopeBytes: 53),
        _Asset(
          sampleCount: 960001,
          measuredPayloadBytes: 1920002,
          measuredEnvelopeBytes: 1920046,
        ),
        _Asset(profile: VoiceWireProfile.unsupported),
        _Asset(parent: _other),
      ]) {
        final f = _Fixture()..next = asset;
        expect(await f.controller.play(f.scope, _parent), isFalse);
        expect(f.controller.state, VoicePlaybackState.unavailable);
        await f.controller.dispose();
        expect(asset.opens, 0);
        expect(asset.revokes, 1);
        expect(asset.closes, 1);
      }
    },
  );

  test(
    'same scope uses single player with explicit pause and local sample seek',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      expect(await f.controller.play(f.scope, _parent), isTrue);
      expect(await f.controller.seekSample(f.scope, _parent, 2), isFalse);
      expect(await f.controller.pause(f.scope, _parent), isTrue);
      expect(await f.controller.seekSample(f.scope, _parent, -1), isFalse);
      expect(await f.controller.seekSample(f.scope, _parent, 4), isFalse);
      expect(await f.controller.seekSample(f.scope, _parent, 3), isTrue);
      expect(f.next.player.seeks, [3]);
      expect(f.next.player.effects, 1);
      expect(f.controller.state, VoicePlaybackState.paused);
      expect(await f.controller.play(f.scope, _parent), isTrue);
      expect(f.fetches, hasLength(1));
      final previousEpisode = f.next.player.currentEpisode!;
      f.next.player.end();
      expect(f.controller.state, VoicePlaybackState.ended);
      expect(await f.controller.play(f.scope, _parent), isTrue);
      f.next.player.end(previousEpisode);
      expect(f.controller.state, VoicePlaybackState.playing);
      expect(f.next.player.seeks, [3, 0]);
      expect(f.next.player.effects, 3);
    },
  );

  test(
    'late fetch after account change never opens or restarts on resume',
    () async {
      final gate = Completer<VoicePlaybackAsset>();
      final f = _Fixture()..fetchGate = gate;
      addTearDown(f.controller.dispose);
      final play = f.controller.play(f.scope, _parent);
      await _turn();
      final newAccount = VoicePlaybackScope(account: Object(), chatId: 'chat');
      f.controller.bind(newAccount);
      f.controller.setForeground(false);
      f.controller.setForeground(true);
      expect(f.fetches.single.cancel.revoked, isTrue);
      expect(await f.controller.play(f.scope, _parent), isFalse);
      gate.complete(f.next);
      expect(await play, isFalse);
      await _turn();
      expect(f.next.opens, 0);
      expect(f.next.closes, 1);
      expect(f.fetches, hasLength(1));
      expect(f.controller.state, VoicePlaybackState.idle);
    },
  );

  test(
    'late open after parent disappears releases player without playing',
    () async {
      final f = _Fixture();
      final gate = Completer<VoicePlaybackPlayer>();
      f.next.openGate = gate;
      addTearDown(f.controller.dispose);
      final play = f.controller.play(f.scope, _parent);
      await _turn();
      expect(f.next.opens, 1);
      f.allowed = false;
      f.controller.recheckAccess();
      gate.complete(f.next.player);
      expect(await play, isFalse);
      await _turn();
      expect(f.next.player.effects, 0);
      expect(f.next.player.revokes, 1);
      expect(f.next.player.closes, 1);
      expect(f.expiryCancelled, isTrue);
    },
  );

  test('another chat voice waits until old buffer actually drains', () async {
    final f = _Fixture();
    addTearDown(f.controller.dispose);
    final first = f.next;
    final gate = Completer<void>();
    first.closeGate = gate;
    expect(await f.controller.play(f.scope, _parent), isTrue);
    f.next = _Asset(parent: _other);
    final replacement = f.controller.play(f.scope, _other);
    expect(first.player.revokes, 1);
    await _turn();
    expect(first.closes, 1);
    expect(f.fetches, hasLength(1));
    gate.complete();
    expect(await replacement, isTrue);
    expect(f.fetches.map((request) => request.parent), [_parent, _other]);
  });

  test(
    'background and deadline revoke a player without queued restart',
    () async {
      final f = _Fixture();
      addTearDown(f.controller.dispose);
      final gate = Completer<void>();
      f.next.player.playGate = gate;
      final play = f.controller.play(f.scope, _parent);
      await _turn();
      f.controller.setForeground(false);
      expect(f.next.player.revokes, 1);
      expect(f.fetches.single.cancel.revoked, isTrue);
      gate.complete();
      expect(await play, isFalse);
      f.controller.setForeground(true);
      await _turn();
      expect(f.next.player.effects, 0);
      expect(f.fetches, hasLength(1));
      f.next = _Asset();
      expect(await f.controller.play(f.scope, _parent), isTrue);
      f.expiry!();
      expect(f.next.player.revokes, 1);
      expect(f.controller.state, VoicePlaybackState.idle);
      await _turn();
      expect(f.fetches, hasLength(2));
    },
  );

  test('failed close blocks another buffer', () async {
    final f = _Fixture();
    addTearDown(f.controller.dispose);
    final first = f.next..failClose = true;
    expect(await f.controller.play(f.scope, _parent), isTrue);
    f.next = _Asset(parent: _other);
    expect(await f.controller.play(f.scope, _other), isFalse);
    expect(first.closes, 1);
    expect(f.fetches, hasLength(1));
    expect(f.controller.state, VoicePlaybackState.unavailable);
  });

  test(
    'dispose revokes in-flight load; late asset closes without opening',
    () async {
      final gate = Completer<VoicePlaybackAsset>();
      final f = _Fixture()..fetchGate = gate;
      final play = f.controller.play(f.scope, _parent);
      await _turn();
      final disposed = f.controller.dispose();
      expect(f.fetches.single.cancel.revoked, isTrue);
      gate.complete(f.next);
      expect(await play, isFalse);
      await disposed;
      expect(f.next.opens, 0);
      expect(f.next.closes, 1);
      expect(await f.controller.play(f.scope, _parent), isFalse);
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/features/chat/application/chat_voice_delivery.dart';
import 'package:campus/src/features/chat/data/chat_voice_wire_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _chat = '11111111-1111-4111-8111-111111111111';
const _voice = '22222222-2222-4222-8222-222222222222';
const _message = '33333333-3333-4333-8333-333333333333';
const _reserveKey = '44444444-4444-4444-8444-444444444444';
const _putKey = '55555555-5555-4555-8555-555555555555';
const _discardKey = '66666666-6666-4666-8666-666666666666';
const _otherVoice = '88888888-8888-4888-8888-888888888888';
const _drafts = '/api/v1/chats/$_chat/voice-uploads';
const _content = '$_drafts/$_voice/content';
const _delivery =
    '/api/v1/chats/$_chat/messages/$_message/voice/$_voice/content';
const _source = (
  chatId: _chat,
  messageId: _message,
  voiceId: _voice,
  frameCount: 2,
);

typedef _WireCall = ({RequestOptions options, Uint8List request});

final class _Wire implements HttpClientAdapter {
  final calls = <_WireCall>[];
  FutureOr<ResponseBody> Function(_WireCall) respond = (_) =>
      throw StateError('Unexpected mock request');

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final collected = BytesBuilder();
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        collected.add(chunk);
      }
    }
    final call = (options: options, request: collected.takeBytes());
    calls.add(call);
    return respond(call);
  }

  @override
  void close({bool force = false}) {}
}

final class _Fixture {
  _Fixture() {
    dio = Dio(BaseOptions(baseUrl: 'https://synthetic.invalid'))
      ..httpClientAdapter = wire;
    dio.interceptors.add(IdempotencyKeyInterceptor(generate: () => 'not-used'));
    dio.interceptors.add(retryInterceptor(dio, [Duration.zero]));
    client = ChatVoiceWireClient(dio, () => owner);
  }

  final wire = _Wire();
  Object owner = Object();
  late final Dio dio;
  late final ChatVoiceWireClient client;

  ChatVoiceUploadAttempt attempt([Uint8List? pcm]) => client.beginUpload(
    chatId: _chat,
    owner: owner,
    pcm: pcm ?? Uint8List.fromList([0, 1, 2, 3]),
    reserveKey: _reserveKey,
    contentKey: _putKey,
    discardKey: _discardKey,
  );

  void close() => dio.close(force: true);
}

ResponseBody _receipt(
  int status, {
  String state = 'pending',
  String id = _voice,
  int size = 4,
  String expiry = '2099-01-01T00:00:00Z',
}) => ResponseBody.fromString(
  jsonEncode({
    'id': id,
    'state': state,
    'size_bytes': size,
    'expires_at': expiry,
  }),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Uint8List _wave(int frames) {
  final length = frames * 2;
  final bytes = Uint8List(44 + length);
  final fields = ByteData.sublistView(bytes);
  void ascii(int offset, String text) => bytes.setAll(offset, asciiCodes(text));
  ascii(0, 'RIFF');
  fields.setUint32(4, length + 36, Endian.little);
  ascii(8, 'WAVEfmt ');
  fields
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 16000, Endian.little)
    ..setUint32(28, 32000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  fields.setUint32(40, length, Endian.little);
  return bytes;
}

List<int> asciiCodes(String value) => value.codeUnits;

ResponseBody _voiceBody(
  Stream<Uint8List> chunks, {
  String type = 'audio/wav',
  int? declared = 48,
  int status = 200,
}) => ResponseBody(
  chunks,
  status,
  headers: {
    Headers.contentTypeHeader: [type],
    if (declared != null) Headers.contentLengthHeader: [declared.toString()],
  },
);

void _bound(_WireCall call, Object owner, Duration expectedDeadline) {
  final options = call.options;
  expect(options.followRedirects, isFalse);
  expect(options.maxRedirects, 0);
  expect(options.headers['Cache-Control'], 'no-cache, no-store');
  expect(options.extra[explicitPrivateRequestExtra], isTrue);
  expect(options.extra[skipConsentGateExtra], isTrue);
  final scope = SessionAccessInterceptor.bindSession(owner);
  for (final entry in scope.entries) {
    expect(options.extra[entry.key], same(entry.value));
  }
  final limits =
      options.extra[privateDocumentRequestExtra] as PrivateDocumentRequest;
  expect(limits.deadline, expectedDeadline);
}

void main() {
  test('leaving during staging prevents a later message request', () async {
    final f = _Fixture();
    addTearDown(f.close);
    final staging = Completer<ResponseBody>();
    final entered = Completer<void>();
    var current = true;
    final draft = ChatVoiceDelivery(
      wire: f.client,
      chatId: _chat,
      owner: f.owner,
      senderId: '91911111-1111-4111-8111-111111111111',
      pcm: Uint8List.fromList([0, 1, 2, 3]),
      isCurrent: () => current,
    );
    addTearDown(draft.close);
    f.wire.respond = (call) => switch (call.options.path) {
      _drafts => _receipt(201),
      _content => () {
        entered.complete();
        return staging.future;
      }(),
      _ => throw StateError('unexpected route'),
    };
    expect(f.wire.calls, isEmpty);
    final submitting = draft.submit();
    final settled = expectLater(submitting, throwsA(isA<DioException>()));
    await entered.future;
    current = false;
    draft.close();
    staging.complete(_receipt(200, state: 'ready'));
    await settled;
    expect(f.wire.calls.map((call) => call.options.path), [_drafts, _content]);
    await expectLater(draft.submit(), throwsStateError);
  });

  test(
    'manual send retries the exact sealed delivery, never the PCM',
    () async {
      const sender = '91911111-1111-4111-8111-111111111111';
      const clientId = '92911111-1111-4111-8111-111111111111';
      const key = '93911111-1111-4111-8111-111111111111';
      final f = _Fixture();
      addTearDown(f.close);
      final upload = f.attempt();
      addTearDown(upload.close);
      final delivered = {
        'id': _message,
        'chat_id': _chat,
        'sender_id': sender,
        'client_id': clientId,
        'sequence': 1,
        'text': '🎙',
        'created_at': '2026-12-13T12:00:00Z',
        'voice': {'id': _voice, 'frame_count': 2},
      };
      f.wire.respond = (call) => switch (call.options.path) {
        _drafts => _receipt(201),
        _content => _receipt(200, state: 'ready'),
        _ => throw StateError('unexpected route'),
      };
      await f.client.reserve(upload, CancelToken());
      await f.client.put(upload, CancelToken());
      final send = f.client.sealForSend(
        upload: upload,
        senderId: sender,
        clientId: clientId,
        sendKey: key,
      );
      addTearDown(send.close);
      expect(upload.receipt, isNull);
      await expectLater(
        f.client.discard(upload, CancelToken()),
        throwsStateError,
      );
      expect(f.wire.calls, hasLength(2));

      var attempts = 0;
      f.wire.respond = (call) {
        expect(call.options.path, '/api/v1/chats/$_chat/messages');
        attempts++;
        final result = attempts == 1 ? <String, Object?>{} : delivered;
        return ResponseBody.fromString(
          jsonEncode(result),
          attempts == 1 ? 503 : 200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      };
      await expectLater(
        f.client.send(send, CancelToken()),
        throwsA(isA<DioException>()),
      );
      expect(attempts, 1);
      final message = await f.client.send(send, CancelToken());
      expect(message.id, _message);
      expect(attempts, 2);
      final deliveries = f.wire.calls.skip(2).toList();
      expect(deliveries[0].request, deliveries[1].request);
      for (final call in deliveries) {
        _bound(call, f.owner, const Duration(seconds: 90));
        expect(call.options.headers[idempotencyKeyHeader], key);
        expect(jsonDecode(utf8.decode(call.request)), {
          'client_id': clientId,
          'text': '',
          'voice_id': _voice,
        });
      }
      f.owner = Object();
      await expectLater(f.client.send(send, CancelToken()), throwsStateError);
      expect(attempts, 2);
    },
  );

  test(
    'explicit reserve, raw PUT and delete have independent scope and keys',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      final original = Uint8List.fromList([0, 1, 2, 3]);
      final attempt = f.attempt(original);
      addTearDown(attempt.close);
      original.fillRange(0, original.length, 99);
      expect(f.wire.calls, isEmpty);
      await expectLater(f.client.put(attempt, CancelToken()), throwsStateError);
      f.wire.respond = (call) {
        return switch ((call.options.method, call.options.path)) {
          ('POST', _drafts) => _receipt(201),
          ('PUT', _content) => _receipt(200, state: 'ready'),
          ('DELETE', '$_drafts/$_voice') => ResponseBody.fromBytes([], 204),
          _ => throw StateError('unexpected route'),
        };
      };
      final reserved = await f.client.reserve(attempt, CancelToken());
      expect(reserved.id, _voice);
      expect(reserved.state, ChatVoiceDraftState.pending);
      final progress = <int>[];
      final ready = await f.client.put(
        attempt,
        CancelToken(),
        onProgress: (sent, total) {
          expect(total, 4);
          progress.add(sent);
        },
      );
      expect(ready.state, ChatVoiceDraftState.ready);
      expect(progress.last, 4);
      await f.client.discard(attempt, CancelToken());
      expect(
        f.wire.calls.map((call) => call.options.headers[idempotencyKeyHeader]),
        [_reserveKey, _putKey, _discardKey],
      );
      expect(jsonDecode(utf8.decode(f.wire.calls.first.request)), {
        'size_bytes': 4,
      });
      expect(f.wire.calls[1].request, [0, 1, 2, 3]);
      expect(f.wire.calls[1].options.contentType, 'application/octet-stream');
      expect(f.wire.calls[1].options.headers['content-encoding'], isNull);
      expect(f.wire.calls[2].request, isEmpty);
      _bound(f.wire.calls.first, f.owner, const Duration(seconds: 90));
      _bound(f.wire.calls[1], f.owner, const Duration(seconds: 120));
      _bound(f.wire.calls[2], f.owner, const Duration(seconds: 90));
      await expectLater(f.client.put(attempt, CancelToken()), throwsStateError);
    },
  );

  test(
    'pending retry never reruns automatically and freezes id/key/raw body',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      final attempt = f.attempt();
      addTearDown(attempt.close);
      f.wire.respond = (_) => _receipt(201);
      await f.client.reserve(attempt, CancelToken());
      f.wire.respond = (_) => _receipt(503);
      await expectLater(
        f.client.put(attempt, CancelToken()),
        throwsA(isA<DioException>()),
      );
      expect(f.wire.calls, hasLength(2));
      f.wire.respond = (_) => _receipt(200, state: 'ready', id: _otherVoice);
      await expectLater(
        f.client.put(attempt, CancelToken()),
        throwsFormatException,
      );
      expect(attempt.receipt?.id, _voice);
      f.wire.respond = (_) => _receipt(200, state: 'ready');
      await f.client.put(attempt, CancelToken());
      for (final call in f.wire.calls.skip(1)) {
        expect(call.options.path, _content);
        expect(call.options.headers[idempotencyKeyHeader], _putKey);
        expect(call.request, [0, 1, 2, 3]);
      }
    },
  );

  test(
    'invalid local PCM, stale session and early cancellation make no request',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      expect(() => f.attempt(Uint8List(0)), throwsFormatException);
      expect(() => f.attempt(Uint8List(3)), throwsFormatException);
      expect(() => f.attempt(Uint8List(1920002)), throwsFormatException);
      final attempt = f.attempt();
      addTearDown(attempt.close);
      final cancelled = CancelToken()..cancel();
      await expectLater(
        f.client.reserve(attempt, cancelled),
        throwsA(isA<DioException>()),
      );
      f.owner = Object();
      await expectLater(
        f.client.reserve(attempt, CancelToken()),
        throwsStateError,
      );
      expect(f.wire.calls, isEmpty);
    },
  );

  test(
    'late reserve with changed account never exposes a draft receipt',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      final attempt = f.attempt();
      addTearDown(attempt.close);
      f.wire.respond = (_) {
        f.owner = Object();
        return _receipt(201);
      };
      await expectLater(
        f.client.reserve(attempt, CancelToken()),
        throwsStateError,
      );
      expect(attempt.receipt, isNull);
    },
  );

  test(
    'scoped canonical WAV returns measured bytes, including exact maximum',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      for (final frames in [2, 960000]) {
        final bytes = _wave(frames);
        bytes[44] = 27;
        f.wire.respond = (_) => _voiceBody(
          Stream.fromIterable([
            Uint8List.sublistView(bytes, 0, 11),
            Uint8List.sublistView(bytes, 11),
          ]),
          declared: bytes.length,
        );
        final wave = await f.client.download(
          (
            chatId: _chat,
            messageId: _message,
            voiceId: _voice,
            frameCount: frames,
          ),
          f.owner,
          CancelToken(),
        );
        final call = f.wire.calls.last;
        expect(call.options.path, _delivery);
        expect(call.options.method, 'GET');
        expect(call.options.headers[idempotencyKeyHeader], isNull);
        expect(call.options.headers['range'], isNull);
        _bound(call, f.owner, const Duration(seconds: 90));
        final limits =
            call.options.extra[privateDocumentRequestExtra]
                as PrivateDocumentRequest;
        expect(limits.maxResponseBytes, 44 + 2 * frames);
        expect(wave.measuredPayloadBytes, frames * 2);
        expect(wave.measuredEnvelopeBytes, 44 + 2 * frames);
        final borrowed = wave.bytesForDecoder;
        expect(borrowed[44], 27);
        expect(() => borrowed[44] = 0, throwsUnsupportedError);
        wave.close();
        expect(borrowed[44], 0);
        expect(() => wave.bytesForDecoder, throwsStateError);
      }
    },
  );

  test('bad body metadata, oversized/truncated body and noncanonical prefix fail closed', () async {
    final f = _Fixture();
    addTearDown(f.close);
    for (final response in [
      _voiceBody(Stream.value(_wave(2)), type: 'application/octet-stream'),
      _voiceBody(Stream.value(_wave(2)), declared: null),
      _voiceBody(Stream.value(_wave(2)), declared: 49),
      _voiceBody(Stream.value(Uint8List(49))),
      _voiceBody(Stream.value(Uint8List.sublistView(_wave(2), 0, 47))),
      _voiceBody(Stream.value(_wave(2)..[22] = 2)),
      _voiceBody(Stream.value(_wave(2)..[40] = 5)),
    ]) {
      final cancel = CancelToken();
      f.wire.respond = (_) => response;
      await expectLater(
        f.client.download(_source, f.owner, cancel),
        throwsFormatException,
      );
      expect(cancel.isCancelled, isTrue);
    }
  });

  test('download rejects redirects without a second request', () async {
    final f = _Fixture();
    addTearDown(f.close);
    f.wire.respond = (_) => _voiceBody(const Stream.empty(), status: 302);
    await expectLater(
      f.client.download(_source, f.owner, CancelToken()),
      throwsA(isA<DioException>()),
    );
    expect(f.wire.calls, hasLength(1));
  });

  test(
    'owner switch inside the stream cancels and releases no bytes',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      final owner = f.owner;
      final cancel = CancelToken();
      Stream<Uint8List> chunks() async* {
        final bytes = _wave(2);
        yield Uint8List.sublistView(bytes, 0, 24);
        f.owner = Object();
        yield Uint8List.sublistView(bytes, 24);
      }

      f.wire.respond = (_) => _voiceBody(chunks());
      await expectLater(
        f.client.download(_source, owner, cancel),
        throwsStateError,
      );
      expect(cancel.isCancelled, isTrue);
      expect(f.wire.calls, hasLength(1));
    },
  );
}

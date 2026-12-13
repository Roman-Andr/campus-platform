import 'dart:async';
import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/core/photos/photo_upload.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/assistant/application/assistant_share.dart';
import 'package:campus/src/features/assistant/application/assistant_share_image.dart';
import 'package:campus/src/features/assistant/application/assistant_share_wait.dart';
import 'package:campus/src/features/assistant/presentation/android_assistant_share.dart';
import 'package:campus/src/features/assistant/presentation/assistant_context.dart';
import 'package:campus/src/features/assistant/presentation/assistant_document.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_draft_thumbnail.dart';
import 'package:campus/src/features/assistant/presentation/assistant_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _channel = MethodChannel('campus/assistant_share');
final _pngShare = {
  'mime': 'image/png',
  'bytes': base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX6cAAAAASUVORK5CYII=',
  ),
};
const _documentOffer = {
  'documentOffer': '12345678-aaaa-bbbb-cccc-123456789abc',
  'mime': 'text/plain',
};

void main() {
  test('a finite share bridge reply reaches its waiting caller', () async {
    final reply = await awaitAssistantShareRead(Future<String>.value('photo'));
    expect(reply, 'photo');
  });

  test(
    'an overdue share reply cannot block or later repopulate the queue',
    () async {
      final old = Completer<String?>();
      final settled = awaitAssistantShareRead(old.future, limit: Duration.zero);
      expect(await settled, isNull);
      old.complete('late photo');
      expect(await settled, isNull);
      final next = await awaitAssistantShareRead(
        Future<String>.value('new photo'),
      );
      expect(next, 'new photo');
    },
  );

  test(
    'a pending share never overwrites the current draft or crosses sessions',
    () {
      final container = ProviderContainer.test();
      final first = Object();
      final second = Object();
      final inbox = container.read(assistantSharedDraftProvider.notifier);
      expect(inbox.offer(first, '\u0000bad'), isFalse);
      expect(inbox.offer(first, 'x' * 8001), isFalse);
      expect(inbox.offer(first, 'https://example.invalid/private'), isTrue);
      expect(inbox.offer(first, 'later'), isFalse);
      final shared = container.read(assistantSharedDraftProvider)!;
      expect(inbox.dismiss(shared, second), isFalse);
      expect(inbox.offer(second, 'second account'), isTrue);
      expect(inbox.dismiss(shared, first), isFalse);
      inbox.discardOther(null);
      expect(container.read(assistantSharedDraftProvider), isNull);
      expect(appendAssistantSharedText('keep', '🪴', 7), 'keep\n\n🪴');
      expect(appendAssistantSharedText('keep', '🪴', 6), isNull);
    },
  );

  testWidgets(
    'an Android share opens a review, never mutates or sends by itself',
    (tester) async {
      final runtime = await _mount(tester);
      final input = find.byType(TextField);
      await tester.enterText(input, 'existing draft');
      const shared = 'https://example.invalid/private';
      runtime.native.pending = shared;
      await _changed(tester);
      expect(find.text(shared), findsOneWidget);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'existing draft',
      );
      expect(runtime.api.sent.map((request) => request.method), ['GET']);

      await tester.tap(find.text('Add to draft'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input).controller!.text,
        'existing draft\n\n$shared',
      );
      expect(runtime.api.sent.map((request) => request.method), ['GET']);

      runtime.native.pending = 'not added';
      await _changed(tester);
      await tester.tap(find.text('Keep draft as is'));
      await tester.pumpAndSettle();
      expect(find.text('not added'), findsNothing);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'existing draft\n\n$shared',
      );
      await runtime.storage.delete();
      runtime.status.set(AuthenticationStatus.unauthenticated);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      expect(runtime.native.activations.last, isNull);
    },
  );

  test(
    'share bridge rejects mislabeled, too large, and untyped image data',
    () {
      expect(AssistantSharedImage.read(_pngShare, 1024), isNotNull);
      expect(AssistantSharedImage.read(_pngShare, 16), isNull);
      expect(
        AssistantSharedImage.read({..._pngShare, 'mime': 'image/jpeg'}, 1024),
        isNull,
      );
      expect(
        AssistantSharedImage.read({
          ..._pngShare,
          'mime': 'image/svg+xml',
        }, 1024),
        isNull,
      );
      expect(
        AssistantSharedImage.read({
          'mime': 'image/png',
          'bytes': [1, 2, 3],
        }, 1024),
        isNull,
      );
      expect(
        AssistantSharedImage.read({'uri': 'content://example/photo'}, 1024),
        isNull,
      );
    },
  );

  testWidgets('an Android photo needs review and never uploads on Add', (
    tester,
  ) async {
    final runtime = await _mount(tester);
    final input = find.byType(TextField);
    await tester.enterText(input, 'existing draft');
    runtime.native.pending = _pngShare;
    await _changed(tester);
    expect(
      find.text('Review shared photo before adding it to this draft.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Remove photo'), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
    await tester.tap(find.text('Add to draft'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove photo'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, 'existing draft');
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
    await runtime.storage.delete();
    runtime.status.set(AuthenticationStatus.unauthenticated);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove photo'), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets(
    'shared document opens only after explicit preview and attaches text only',
    (tester) async {
      var previews = 0;
      final runtime = await _mount(
        tester,
        startOutside: true,
        withBranchHistory: true,
        documentPreview:
            ({required fileFormat, required body, cancelToken}) async {
              previews++;
              expect(fileFormat, AssistantDocumentFormat.txt);
              expect(body, utf8.encode('transient source'));
              return const AssistantDocumentPreview(
                excerptMaxChars: 250,
                sections: [
                  AssistantDocumentSection(text: 'Chosen visible text.'),
                ],
              );
            },
      );
      unawaited(runtime.router.push<void>(AppRoutes.assistantFor('planning')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'keep this draft');
      final branch = find.byTooltip(
        'Branch from this message',
        skipOffstage: false,
      );
      expect(branch, findsOneWidget);
      runtime.native.pending = _documentOffer;
      runtime.native.documentReply = {
        'mime': 'text/plain',
        'bytes': Uint8List.fromList(utf8.encode('transient source')),
      };
      await _changed(tester);
      expect(
        find.textContaining('Your selected file goes to the Campus server'),
        findsOneWidget,
      );
      expect(runtime.native.documentReads, isEmpty);
      expect(previews, 0);
      await tester.tap(
        find.widgetWithText(FilledButton, 'Document text preview'),
      );
      await tester.pumpAndSettle();
      expect(
        runtime.native.documentReads.single['documentOffer'],
        _documentOffer['documentOffer'],
      );
      expect(
        runtime.native.documentReads.single['owner'],
        runtime.native.activations.last,
      );
      expect(previews, 1);
      expect(branch, findsNothing);
      await tester.tap(find.text('Use this whole text'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Attach selected text'),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove document excerpt'), findsOneWidget);
      expect(branch, findsOneWidget);
      expect(find.text('keep this draft'), findsOneWidget);
      expect(runtime.api.sent.map((request) => request.method), ['GET']);
      expect(runtime.api.sent.single.query['conversation_id'], 'planning');
    },
  );

  testWidgets('a timed-out document read falls back without using its bytes', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    final runtime = await _mount(
      tester,
      documentPreview:
          ({required fileFormat, required body, cancelToken}) async =>
              throw StateError('A timed-out share cannot request a preview.'),
    );
    await tester.enterText(find.byType(TextField), 'keep this draft');
    runtime.native.pending = _documentOffer;
    runtime.native.delayedDocument = pending;
    await _changed(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Document text preview'),
    );
    await tester.pump();
    expect(runtime.native.documentReads, hasLength(1));
    pending.completeError(PlatformException(code: 'assistant_share_timeout'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not read the shared document'),
      findsOneWidget,
    );
    expect(find.byType(AssistantDocumentDialog), findsNothing);
    expect(find.byTooltip('Remove document excerpt'), findsNothing);
    expect(find.text('keep this draft'), findsOneWidget);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('a late shared document read cannot cross an account change', (
    tester,
  ) async {
    final result = Completer<Object?>();
    final runtime = await _mount(
      tester,
      documentPreview:
          ({required fileFormat, required body, cancelToken}) async =>
              throw StateError(
                'A previous account must never send document bytes.',
              ),
    );
    runtime.native.pending = _documentOffer;
    runtime.native.delayedDocument = result;
    await _changed(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Document text preview'),
    );
    await tester.pump();
    expect(runtime.native.documentReads, hasLength(1));
    await runtime.storage.write(const AuthToken(accessToken: 'other-account'));
    runtime.status.set(AuthenticationStatus.unauthenticated);
    await tester.pump();
    result.complete({
      'mime': 'text/plain',
      'bytes': Uint8List.fromList([65]),
    });
    await tester.pumpAndSettle();
    expect(find.byType(AssistantDocumentDialog), findsNothing);
    expect(find.byTooltip('Remove document excerpt'), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('unmount removes only the private shared-document modal', (
    tester,
  ) async {
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    final runtime = await _mount(
      tester,
      showAssistant: show,
      documentPreview:
          ({required fileFormat, required body, cancelToken}) async =>
              const AssistantDocumentPreview(
                excerptMaxChars: 250,
                sections: [
                  AssistantDocumentSection(text: 'Private shared preview.'),
                ],
              ),
    );
    runtime.native.pending = _documentOffer;
    runtime.native.documentReply = {
      'mime': 'text/plain',
      'bytes': Uint8List.fromList([65]),
    };
    await _changed(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Document text preview'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AssistantDocumentDialog), findsOneWidget);
    expect(find.text('Private shared preview.'), findsOneWidget);
    show.value = false;
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Replacement page'), findsOneWidget);
    expect(find.byType(AssistantDocumentDialog), findsNothing);
    expect(find.text('Private shared preview.'), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('native expiry removes only the matching document offer', (
    tester,
  ) async {
    final runtime = await _mount(tester);
    runtime.native.pending = _documentOffer;
    await _changed(tester);
    final preview = find.widgetWithText(FilledButton, 'Document text preview');
    expect(preview, findsOneWidget);

    Future<void> expire(String id) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('documentExpired', id),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await expire('different-offer');
    expect(preview, findsOneWidget);
    await expire(_documentOffer['documentOffer']!);
    expect(preview, findsNothing);
    expect(runtime.native.documentReads, isEmpty);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  for (final oversize in [false, true]) {
    testWidgets('JPEG review previews only bounded inputs: oversize=$oversize', (
      tester,
    ) async {
      final runtime = await _mount(tester);
      final bytes = image.encodeJpg(image.Image(width: 2, height: 2));
      if (oversize) {
        final sof = List.generate(
          bytes.length - 1,
          (i) => i,
        ).firstWhere((i) => bytes[i] == 0xff && bytes[i + 1] == 0xc0);
        // Change dimensions in the SOF header, not pixel data or transfer size.
        bytes.setRange(sof + 5, sof + 9, [0x20, 0, 0x20, 0]);
      }
      runtime.native.pending = {'mime': 'image/jpeg', 'bytes': bytes};
      await _changed(tester);
      final count = oversize ? findsNothing : findsOneWidget;
      expect(find.byType(AssistantPhotoDraftThumbnail), count);
      await tester.tap(find.text('Add to draft'));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPhotoDraftThumbnail), count);
      expect(find.byTooltip('Remove photo'), findsOneWidget);
      expect(runtime.api.sent.map((request) => request.method), ['GET']);
    });
  }

  for (final timeout in [true, false]) {
    testWidgets(
      timeout
          ? 'photo read preserves the draft and suggests manual selection on timeout'
          : 'photo read preserves the draft silently on cancellation',
      (tester) async {
        final runtime = await _mount(tester);
        await tester.enterText(find.byType(TextField), 'unfinished draft');
        final read = Completer<String?>();
        runtime.native.delayed = read;
        await _changed(tester);
        if (timeout) {
          await tester.pump(const Duration(seconds: 8));
          read.completeError(
            PlatformException(code: 'assistant_share_timeout'),
          );
        } else {
          read.complete(null);
        }
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Could not read the shared photo. '
            'You can choose it again using Attach photo.',
          ),
          timeout ? findsOneWidget : findsNothing,
        );
        if (!timeout) expect(find.byType(SnackBar), findsNothing);
        expect(find.text('unfinished draft'), findsOneWidget);
        expect(runtime.container.read(assistantSharedDraftProvider), isNull);
        expect(runtime.api.sent.map((request) => request.method), ['GET']);
      },
    );
  }

  testWidgets('a share preserves a pushed named conversation and its draft', (
    tester,
  ) async {
    final runtime = await _mount(tester, startOutside: true);
    unawaited(runtime.router.push<void>(AppRoutes.assistantFor('planning')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'named draft');
    runtime.native.pending = _pngShare;
    await _changed(tester);

    expect(
      tester
          .widget<AssistantScreen>(find.byType(AssistantScreen))
          .conversationId,
      'planning',
    );
    expect(runtime.api.sent.single.query['conversation_id'], 'planning');
    await tester.tap(find.text('Add to draft'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove photo'), findsOneWidget);
    expect(find.text('named draft'), findsOneWidget);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('a share stays pending without leaving a temporary route', (
    tester,
  ) async {
    final runtime = await _mount(tester, startOutside: true);
    unawaited(runtime.router.push<void>(AppRoutes.temporaryAssistant));
    await tester.pumpAndSettle();
    runtime.native.pending = _pngShare;
    await _changed(tester);

    expect(find.text('Temporary route fixture'), findsOneWidget);
    expect(find.byType(AssistantScreen), findsNothing);
    expect(
      runtime.container.read(assistantSharedDraftProvider)?.image,
      isNotNull,
    );
    expect(runtime.api.sent, isEmpty);

    runtime.router.pop();
    unawaited(runtime.router.push<void>(AppRoutes.assistantFor('planning')));
    await tester.pumpAndSettle();
    expect(find.text('Add to draft'), findsOneWidget);
    expect(find.byTooltip('Remove photo'), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets(
    'cold text share opens the assistant only for a restored session',
    (tester) async {
      final runtime = await _mount(
        tester,
        startOutside: true,
        coldShare: 'text from the OS',
      );
      expect(find.byType(AssistantScreen), findsOneWidget);
      expect(find.text('text from the OS'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(runtime.api.sent.map((request) => request.method), ['GET']);
    },
  );

  testWidgets(
    'cold share is not recovered by the next account after signed-out startup',
    (tester) async {
      final runtime = await _mount(
        tester,
        startOutside: true,
        signedIn: false,
        coldShare: 'private discarded text',
      );
      expect(runtime.native.activations, [null]);
      expect(runtime.native.reads, isEmpty);
      await runtime.storage.write(
        const AuthToken(accessToken: 'test-next-account'),
      );
      runtime.status.set(AuthenticationStatus.authenticated);
      await tester.pumpAndSettle();
      expect(find.byType(AssistantScreen), findsNothing);
      expect(runtime.container.read(assistantSharedDraftProvider), isNull);
      expect(runtime.api.sent, isEmpty);
    },
  );

  testWidgets(
    'a late gallery result cannot restore photos after account change',
    (tester) async {
      final picker = _DeferredPhotoPicker();
      final runtime = await _mount(tester, picker: picker);
      runtime.native.pending = 'draft text from account A';
      await _changed(tester);
      await tester.tap(find.text('Add to draft'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Attach photo'));
      await tester.pump();
      expect(picker.calls, 1);

      await runtime.storage.delete();
      runtime.status.set(AuthenticationStatus.unauthenticated);
      await tester.pump();
      await runtime.storage.write(
        const AuthToken(accessToken: 'test-account-b'),
      );
      runtime.status.set(AuthenticationStatus.authenticated);
      await tester.pump();

      picker.result.complete([
        XFile.fromData(
          _pngShare['bytes']! as Uint8List,
          name: 'old-account.png',
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('draft text from account A'), findsNothing);
      expect(find.text('old-account.png'), findsNothing);
      expect(find.byTooltip('Remove photo'), findsNothing);
      expect(runtime.api.sent.map((request) => request.method), ['GET']);
    },
  );

  testWidgets('account change discards both the shared draft and Campus card', (
    tester,
  ) async {
    const card = (
      kind: AssistantContextKind.listing,
      id: 'f1219d7a-ecda-4c3d-b851-810256273610',
    );
    final runtime = await _mount(tester, card: card);
    expect(find.text('Account A Campus card'), findsOneWidget);
    runtime.native.pending = 'private shared draft';
    await _changed(tester);
    await tester.tap(find.text('Add to draft'));
    await tester.pumpAndSettle();
    expect(find.text('private shared draft'), findsOneWidget);

    await runtime.storage.delete();
    runtime.status.set(AuthenticationStatus.unauthenticated);
    await tester.pump();
    await runtime.storage.write(const AuthToken(accessToken: 'test-account-b'));
    runtime.status.set(AuthenticationStatus.authenticated);
    await tester.pumpAndSettle();

    expect(find.text('private shared draft'), findsNothing);
    expect(find.text('Account A Campus card'), findsNothing);
    expect(
      runtime.router.routeInformationProvider.value.uri.queryParameters,
      isEmpty,
    );
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  testWidgets('document picker cannot start without an active account', (
    tester,
  ) async {
    var picks = 0;
    final runtime = await _mount(
      tester,
      signedIn: false,
      onDocumentPick: () => picks++,
      documentPreview: ({required fileFormat, required body, cancelToken}) {
        throw StateError('Signed-out selection cannot produce a preview.');
      },
    );
    final attach = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Choose a document',
    );
    expect(tester.widget<IconButton>(attach).onPressed, isNull);
    expect(picks, 0);

    await runtime.storage.write(const AuthToken(accessToken: 'test-account-b'));
    runtime.status.set(AuthenticationStatus.authenticated);
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(attach).onPressed, isNotNull);
    expect(picks, 0);
    expect(find.byType(AssistantDocumentDialog), findsNothing);
    expect(runtime.api.sent.map((request) => request.method), ['GET']);
  });

  for (final delayed in [false, true]) {
    testWidgets('account change hides a private document preview ($delayed)', (
      tester,
    ) async {
      const document = AssistantDocumentPreview(
        excerptMaxChars: 250,
        sections: [
          AssistantDocumentSection(page: 1, text: 'Private account A excerpt.'),
        ],
      );
      final pending = Completer<AssistantDocumentPreview>();
      CancelToken? previewToken;
      final runtime = await _mount(
        tester,
        documentPreview: ({required fileFormat, required body, cancelToken}) {
          expect(fileFormat, AssistantDocumentFormat.pdf);
          expect(body, [1, 2, 3]);
          previewToken = cancelToken;
          return delayed ? pending.future : Future.value(document);
        },
      );
      await tester.tap(find.byTooltip('Choose a document'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Choose a document'));
      await tester.pumpAndSettle();

      expect(previewToken, isNotNull);
      expect(
        find.byType(AssistantDocumentDialog),
        delayed ? findsNothing : findsOneWidget,
      );

      await runtime.storage.delete();
      runtime.status.set(AuthenticationStatus.unauthenticated);
      await tester.pumpAndSettle();
      await runtime.storage.write(
        const AuthToken(accessToken: 'test-account-b'),
      );
      runtime.status.set(AuthenticationStatus.authenticated);
      if (delayed) pending.complete(document);
      await tester.pumpAndSettle();

      expect(previewToken!.isCancelled, isTrue);
      expect(find.byType(AssistantDocumentDialog), findsNothing);
      expect(find.text('Old-account.pdf'), findsNothing);
      expect(runtime.api.sent.map((request) => request.method), ['GET']);
    });
  }

  testWidgets('late native payload from the old account is discarded', (
    tester,
  ) async {
    final runtime = await _mount(tester);
    final initialNonce = runtime.native.activations.last;
    final late = Completer<String?>();
    runtime.native.delayed = late;
    await _changed(tester);
    expect(runtime.native.reads.last, initialNonce);

    await runtime.storage.delete();
    runtime.status.set(AuthenticationStatus.unauthenticated);
    await tester.pump();
    await runtime.storage.write(const AuthToken(accessToken: 'test-account-b'));
    runtime.status.set(AuthenticationStatus.authenticated);
    await tester.pump();
    late.complete('private text from account A');
    await tester.pumpAndSettle();

    expect(find.text('private text from account A'), findsNothing);
    expect(runtime.container.read(assistantSharedDraftProvider), isNull);
    expect(runtime.native.activations, contains(null));
    expect(runtime.native.activations.last, isNot(initialNonce));
    expect(
      runtime.api.sent.where((request) => request.method == 'POST'),
      isEmpty,
    );
  });
}

class _DeferredPhotoPicker implements PhotoPicker {
  final result = Completer<List<XFile>>();
  int calls = 0;

  @override
  bool get hasCamera => false;

  @override
  Future<XFile?> camera() async => null;

  @override
  Future<List<XFile>> gallery({required int limit}) {
    calls++;
    return result.future;
  }
}

class _TestStatus extends AuthStatus {
  _TestStatus(this.initial);

  final AuthenticationStatus initial;

  @override
  Future<AuthenticationStatus> build() async => initial;

  void set(AuthenticationStatus status) => state = AsyncData(status);
}

class _NativeShare {
  Object? pending;
  Completer<String?>? delayed;
  final activations = <String?>[];
  final reads = <String>[];
  Object? documentReply;
  Completer<Object?>? delayedDocument;
  final documentReads = <Map<Object?, Object?>>[];

  Future<Object?> call(MethodCall call) async {
    switch (call.method) {
      case 'activate':
        final owner = call.arguments as String?;
        if (owner == null) pending = null;
        activations.add(owner);
        return null;
      case 'invalidate':
        pending = null;
        return null;
      case 'take':
        final args = call.arguments as Map<Object?, Object?>;
        reads.add(args['owner']! as String);
        final wait = delayed;
        delayed = null;
        final text = pending;
        pending = null;
        return wait == null ? text : await wait.future;
      case 'readDocument':
        final args = call.arguments as Map<Object?, Object?>;
        documentReads.add(args);
        final wait = delayedDocument;
        delayedDocument = null;
        final result = documentReply;
        documentReply = null;
        return wait == null ? result : await wait.future;
      case 'discardDocument':
        return null;
      default:
        throw MissingPluginException();
    }
  }
}

Future<void> _changed(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('changed')),
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<
  ({
    _NativeShare native,
    FakeHttpAdapter api,
    _TestStatus status,
    AuthStorage storage,
    ProviderContainer container,
    GoRouter router,
  })
>
_mount(
  WidgetTester tester, {
  bool startOutside = false,
  bool signedIn = true,
  String? coldShare,
  PhotoPicker? picker,
  AssistantContextTarget? card,
  AssistantDocumentPreviewer? documentPreview,
  VoidCallback? onDocumentPick,
  ValueNotifier<bool>? showAssistant,
  bool withBranchHistory = false,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final native = _NativeShare()..pending = coldShare;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    _channel,
    native.call,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    ),
  );
  final status = _TestStatus(
    signedIn
        ? AuthenticationStatus.authenticated
        : AuthenticationStatus.unauthenticated,
  );
  final storage = AuthStorage(campusSecureStorage, isWeb: true);
  if (signedIn) {
    await storage.write(const AuthToken(accessToken: 'test-account-a'));
  }
  final api = FakeHttpAdapter()
    ..reply(200, {
      if (withBranchHistory) 'conversation_id': 'planning',
      'items': <Object?>[
        if (withBranchHistory)
          {
            'id': 'completed-shared-source-turn',
            'created_at': '2026-12-12T10:00:00Z',
            'prompt': 'Existing question',
            'answer': 'Existing answer',
            'tokens': 12,
            'listing_ids': <String>[],
            'read_calls': <String>[],
          },
      ],
      'next_page': null,
      'provider_consent_required': false,
      'message_max_chars': 2000,
      'photo_limit': 4,
    });
  final dio = Dio()..httpClientAdapter = api;
  addTearDown(() => dio.close(force: true));
  final container = ProviderContainer.test(
    overrides: [
      authStatusProvider.overrideWith(() => status),
      authStorageProvider.overrideWithValue(storage),
      campusApiProvider.overrideWithValue(CampusApi(dio)),
      if (picker != null) photoPickerProvider.overrideWithValue(picker),
      if (documentPreview != null) ...[
        assistantDocumentPickerProvider.overrideWithValue((_) async {
          onDocumentPick?.call();
          return XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            name: 'Old-account.pdf',
            path: 'Old-account.pdf',
          );
        }),
        assistantDocumentPreviewProvider.overrideWithValue(documentPreview),
      ],
      if (card != null)
        assistantContextPreviewProvider.overrideWith(
          (ref, scope) async => AssistantContextPreview(
            target: AssistantContextRef(
              kind: scope.target.kind,
              id: scope.target.id,
            ),
            title: 'Account A Campus card',
          ),
        ),
    ],
  );
  final router = GoRouter(
    initialLocation: startOutside
        ? '/'
        : card != null
        ? assistantContextLocation(card)!
        : AppRoutes.assistant,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
      GoRoute(
        path: AppRoutes.temporaryAssistant,
        builder: (_, _) =>
            const Scaffold(body: Text('Temporary route fixture')),
      ),
      GoRoute(
        path: AppRoutes.assistant,
        builder: (_, state) {
          final thread = state.uri.queryParameters['conversation'];
          final screen = AssistantScreen(
            key: ValueKey(thread),
            conversationId: thread,
            initialContext: readAssistantContext(state.uri),
          );
          return showAssistant == null
              ? screen
              : ValueListenableBuilder(
                  valueListenable: showAssistant,
                  builder: (_, visible, _) => visible
                      ? screen
                      : const Scaffold(body: Text('Replacement page')),
                );
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        builder: (_, child) =>
            AndroidAssistantShare(router: router, child: child!),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    native: native,
    api: api,
    status: status,
    storage: storage,
    container: container,
    router: router,
  );
}

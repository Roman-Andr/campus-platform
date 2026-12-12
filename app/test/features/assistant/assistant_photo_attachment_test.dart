import 'dart:async';
import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/assistant/data/assistant_api.dart';
import 'package:campus/src/features/assistant/data/assistant_photos.dart';
import 'package:campus/src/features/assistant/presentation/assistant_action_view.dart';
import 'package:campus/src/features/assistant/presentation/assistant_photo_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

const _card = {
  'id': 'sample-action',
  'operation': 'attach_assistant_photo',
  'label': 'Attach this photo',
  'consequence': 'Visible to the listing audience',
  'target_id': 'sample-listing',
  'target_label': 'My listing',
  'parameters': {'photo_id': 'sample-photo'},
  'state': 'proposed',
  'expires_at': '2099-12-03T10:10:00Z',
};

void main() {
  test(
    'uses the dedicated approval endpoint and includes the shown photo id',
    () async {
      final adapter = FakeHttpAdapter()
        ..reply(200, {..._card, 'state': 'confirmed'});
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final api = AssistantApi(CampusApi(dio).assistant);
      final result = await api.resolve(
        AssistantActionCard.fromJson(_card),
        AssistantDecision.confirm,
        'approval-key',
        CancelToken(),
        conversationId: 'sample-conversation',
      );
      expect(result.state, ActionState.confirmed);
      final sent = adapter.sent.single;
      expect(sent.path, endsWith('/sample-action/confirm-photo'));
      expect(sent.json, {
        'photo_id': 'sample-photo',
        'conversation_id': 'sample-conversation',
      });
      expect(sent.headers['Idempotency-Key'], 'approval-key');
    },
  );

  testWidgets('approval only enables after the exact preview renders', (
    tester,
  ) async {
    final photo = _PendingPhoto();
    final image = MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX6cAAAAASUVORK5CYII=',
      ),
    );
    var approvals = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assistantPhotosProvider.overrideWithValue(photo),
          assistantPhotoImageProvider.overrideWithValue((_) => image),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: AssistantActionView(
              card: AssistantActionCard.fromJson(_card),
              onConfirm: () => approvals++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(find.text('My listing'), findsOneWidget);

    photo.completed.complete(
      AssistantPhotoOutput.fromJson({
        'url': 'http://unused.test/photo',
        'preview_url': 'http://unused.test/preview',
        'expires_at': '2099-12-03T10:10:00Z',
      }),
    );
    await tester.runAsync(() async {
      await tester.pump();
      await precacheImage(image, tester.element(confirm));
    });
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    expect(approvals, 1);
  });
}

class _PendingPhoto implements AssistantPhotos {
  final completed = Completer<AssistantPhotoOutput>();

  @override
  Future<AssistantPhotoOutput> get(String id, CancelToken cancel) {
    expect(id, 'sample-photo');
    return completed.future;
  }

  @override
  Future<String> upload(AssistantPhotoDraft draft, CancelToken cancel) =>
      throw UnimplementedError();
}

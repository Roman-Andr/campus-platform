import 'dart:async';

import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/design_system/components/feedback_panel.dart';
import 'package:campus/src/core/design_system/foundations/palette.dart';
import 'package:campus/src/core/design_system/theme/campus_theme.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/qr/application/offline_qr_meeting.dart';
import 'package:campus/src/features/qr/application/offline_qr_queue.dart';
import 'package:campus/src/features/qr/application/qr_providers.dart';
import 'package:campus/src/features/qr/data/device_key_manager.dart';
import 'package:campus/src/features/qr/data/device_key_store.dart';
import 'package:campus/src/features/qr/data/offline_qr_store.dart';
import 'package:campus/src/features/qr/domain/qr_action.dart';
import 'package:campus/src/features/qr/domain/qr_document.dart';
import 'package:campus/src/features/qr/presentation/meeting_qr_code.dart';
import 'package:campus/src/features/qr/presentation/offline_qr_entry.dart';
import 'package:campus/src/features/qr/presentation/offline_qr_screen.dart';
import 'package:campus/src/features/qr/presentation/qr_camera.dart';
import 'package:clock/clock.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import 'fixtures.dart';
import 'offline_qr_queue_test.dart' show offlineDocument, offlineConfirmationId;
import 'qr_widget_test.dart' show fakeCamera;

const _owner = 'offline-widget-session';
const _ids = (qrListingId, qrInteractionId);
const _screen = OfflineQrScreen(
  listingId: qrListingId,
  interactionId: qrInteractionId,
);

class _OfflineNetwork extends NetworkStatus {
  @override
  bool build() => false;
}

class _WidgetQueueStore extends OfflineQrStore {
  _WidgetQueueStore(super.db);

  final rows = StreamController<List<OfflineQrScanRow>>.broadcast(sync: true);
  int writes = 0;
  OfflineQrScanRow? last;

  @override
  Future<void> enqueue(
    String owner,
    QrScanDocument document,
    OfflineQrPayload payload,
  ) async {
    writes++;
    final scan = _row();
    last = scan;
    rows.add([scan]);
  }

  @override
  Stream<List<OfflineQrScanRow>> watch(
    String owner,
    (String, String) ids,
  ) async* {
    yield [?last];
    yield* rows.stream;
  }
}

OfflineQrScanRow _row({String? outcome, String? problem}) => OfflineQrScanRow(
  owner: _owner,
  confirmationId: offlineConfirmationId,
  listingId: qrListingId,
  interactionId: qrInteractionId,
  action: QrAction.loanReturn.name,
  idempotencyKey: 'widget-example',
  issuedAt: DateTime.utc(2027, 1, 15, 12),
  outcome: outcome,
  problemCode: problem,
);

OfflineQrMeeting _meeting({OfflineQrPreparation? preparation}) =>
    OfflineQrMeeting(
      viewerId: userJson['id']! as String,
      otherId: qrOtherId,
      title: 'Настольная лампа',
      timezone: 'Europe/Minsk',
      actions: const [QrAction.loanHandover, QrAction.loanReturn],
      preparation: preparation,
    );

Future<AppLocalizations> _pump(
  WidgetTester tester, {
  required _WidgetQueueStore store,
  OfflineQrMeeting? meeting,
  QrCameraBuilder? camera,
  DeviceKeyManager? keys,
  QrAction? preferredAction,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = const Size(360, 744)
    ..devicePixelRatio = 1;
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() {
    tester.view.reset();
    debugDefaultTargetPlatformOverride = null;
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        networkStatusProvider.overrideWith(_OfflineNetwork.new),
        networkAvailabilityProvider.overrideWith((ref) => Stream.value(false)),
        offlineQrOwnerProvider.overrideWith((ref) async => _owner),
        offlineQrMeetingProvider(_ids).overrideWith((ref) async => meeting),
        offlineQrStoreProvider.overrideWithValue(store),
        if (keys != null) deviceKeyManagerProvider.overrideWithValue(keys),
        if (camera != null) qrCameraBuilderProvider.overrideWithValue(camera),
      ],
      child: MaterialApp(
        theme: CampusTheme.build(PaletteId.lavender, brightness),
        locale: locale,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: preferredAction == null
            ? _screen
            : Scaffold(
                body: OfflineQrEntry(
                  listingId: qrListingId,
                  interactionId: qrInteractionId,
                  preferredAction: preferredAction,
                ),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (preferredAction != null) {
    final l = AppLocalizations.of(tester.element(find.byType(OfflineQrEntry)));
    await _tap(tester, find.text(l.offlineQrEntry));
  }
  return AppLocalizations.of(tester.element(find.byType(OfflineQrScreen)));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final (label, codeBuilder, notice) in [
    (
      'v1 is refused without a connection',
      () async => (await qrSignedDocument()).encode(),
      (AppLocalizations l) => l.offlineQrSwapRoles,
    ),
    (
      'a different interaction is rejected before saving',
      () async => (await offlineDocument(interactionId: qrKeyId)).encode(),
      (AppLocalizations l) => l.qrScannerWrongInteraction,
    ),
    (
      'the showing participant cannot save their own scan',
      () async =>
          (await offlineDocument(presenterId: userJson['id']! as String))
              .encode(),
      (AppLocalizations l) => l.qrScannerOwnCode,
    ),
  ]) {
    testWidgets(label, (tester) async {
      final store = _WidgetQueueStore(createTestDatabase());
      addTearDown(store.rows.close);
      final code = await tester.runAsync(codeBuilder);
      final l = await _pump(
        tester,
        store: store,
        meeting: _meeting(),
        camera: fakeCamera(() => code!),
      );
      await _tap(tester, find.text(l.offlineQrScan));
      await _tap(tester, find.byKey(const Key('fake-scan')));
      expect(find.text(notice(l)), findsOneWidget);
      expect(find.text(l.offlineQrSave), findsNothing);
      expect(store.writes, 0);
    });
  }

  testWidgets('loan action is reviewed, then saved as waiting', (tester) async {
    final store = _WidgetQueueStore(createTestDatabase());
    addTearDown(store.rows.close);
    final document = await tester.runAsync(offlineDocument);
    final l = await _pump(
      tester,
      store: store,
      meeting: _meeting(),
      camera: fakeCamera(() => document!.encode()),
    );
    await _tap(tester, find.text(l.offlineQrScan));
    await _tap(tester, find.byKey(const Key('fake-scan')));
    expect(find.text(l.offlineQrReturnAction), findsOneWidget);
    expect(store.writes, 0);
    await _tap(tester, find.text(l.offlineQrSave));
    expect(store.writes, 1);
    expect(find.text(l.offlineQrPending), findsOneWidget);
    expect(find.text(l.offlineQrConfirmed), findsNothing);
    expect(find.textContaining('15:00'), findsOneWidget);
  });

  for (final action in [QrAction.loanHandover, QrAction.loanReturn]) {
    testWidgets(
      'shows the preferred ${action.name} offline with the registered key',
      (tester) async {
        var now = DateTime.utc(2027, 1, 15, 12);
        await withClock(Clock(() => now), () async {
          final store = _WidgetQueueStore(createTestDatabase());
          addTearDown(store.rows.close);
          final registrar = FakeDeviceKeyRegistrar((_) async => qrKeyId);
          final keys = DeviceKeyManager(
            InMemoryDeviceKeyStore()
              ..saved = const StoredDeviceKey(seed: qrSeed, keyId: qrKeyId),
            registrar,
          );
          final l = await _pump(
            tester,
            store: store,
            keys: keys,
            preferredAction: action,
            meeting: _meeting(
              preparation: const OfflineQrPreparation(
                keyId: qrKeyId,
                offset: Duration(minutes: -3),
                ttl: Duration(hours: 24),
              ),
            ),
          );
          final handover = find.widgetWithText(
            ChoiceChip,
            l.offlineQrHandoverAction,
          );
          final returnItem = find.widgetWithText(
            ChoiceChip,
            l.offlineQrReturnAction,
          );
          expect(
            tester.widget<ChoiceChip>(handover).selected,
            action == QrAction.loanHandover,
          );
          expect(
            tester.widget<ChoiceChip>(returnItem).selected,
            action == QrAction.loanReturn,
          );
          await _tap(tester, find.text(l.offlineQrShow));
          final shown = tester.widget<MeetingQrCode>(
            find.byType(MeetingQrCode),
          );
          final payload = shown.document.offlinePayload!;
          expect(payload.action, action);
          expect(payload.meeting.keyId, qrKeyId);
          expect(payload.meeting.issuedAt, DateTime.utc(2027, 1, 15, 11, 57));
          expect(registrar.calls, isEmpty);
          const ttl = Duration(hours: 24);
          now = now.add(ttl);
          await tester.pump(ttl);
          expect(find.byType(MeetingQrCode), findsNothing);
          expect(find.text(l.qrScannerExpired), findsOneWidget);
        });
      },
    );
  }

  for (final (brightness, locale, scale, outcome, code) in [
    (Brightness.light, const Locale('ru'), 1.0, null, null),
    (Brightness.dark, const Locale('en'), 2.0, 'rejected', 'qr_key_invalid'),
    (Brightness.light, const Locale('en'), 1.0, 'rejected', 'qr_expired'),
    (Brightness.light, const Locale('ru'), 1.0, 'confirmed', null),
  ]) {
    testWidgets(
      'status has accessible feedback in ${brightness.name} at $scale× (${code ?? outcome ?? 'pending'})',
      (tester) async {
        final store = _WidgetQueueStore(createTestDatabase())
          ..last = _row(outcome: outcome, problem: code);
        addTearDown(store.rows.close);
        final semantics = tester.ensureSemantics();
        final l = await _pump(
          tester,
          store: store,
          meeting: _meeting(),
          brightness: brightness,
          locale: locale,
          textScale: scale,
        );
        final (title, description, tone) = switch (outcome) {
          'confirmed' => (
            l.offlineQrConfirmed,
            l.offlineQrConfirmedHint,
            NoticeTone.success,
          ),
          'rejected' => (
            l.offlineQrRejected,
            code == 'qr_key_invalid'
                ? l.offlineQrKeyInvalid
                : l.qrScannerExpired,
            NoticeTone.error,
          ),
          _ => (l.offlineQrPending, l.offlineQrPendingHint, NoticeTone.warning),
        };
        final notice = find.ancestor(
          of: find.text(title),
          matching: find.byType(InlineNotice),
        );
        expect(tester.widget<InlineNotice>(notice).tone, tone);
        expect(find.text(description), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(title))),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        final open = find.text(l.offlineQrOpenTask);
        await tester.ensureVisible(open);
        await tester.pumpAndSettle();
        expect(open.hitTestable(), findsOneWidget);
        semantics.dispose();
      },
    );
  }
}

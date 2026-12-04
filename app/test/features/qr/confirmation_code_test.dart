import 'dart:async';
import 'dart:io';

import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_en.dart';
import 'package:campus/src/core/l10n/generated/app_localizations_ru.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/qr/application/confirmation_code.dart';
import 'package:campus/src/features/qr/domain/qr_availability.dart';
import 'package:campus/src/features/qr/presentation/confirmation_code_field.dart';
import 'package:campus/src/features/qr/presentation/confirmation_code_screen.dart';
import 'package:campus/src/features/qr/presentation/qr_camera.dart';
import 'package:campus/src/features/qr/presentation/qr_scanner_screen.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/confirmation_privacy.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/fixtures.dart';
import 'fixtures.dart';

final _l = AppLocalizationsEn();
final _now = DateTime.utc(2027, 1, 15, 9);
const _interaction = '/listings/$qrListingId/interactions/$qrInteractionId';
const _endpoint = '/api/v1$_interaction/code';
const _code = '004219';
final _input = find.byKey(const Key('confirmation-code-input'));
final _check = find.byKey(const Key('confirmation-code-confirm'));

class _Server {
  _Server({this.kind = 'giveaway', this.denied = false, this.photo = false}) {
    adapter.route((options) {
      final path = options.path;
      if (path.endsWith('/token/refresh')) return jsonBody(200, tokensJson(1));
      if (path.endsWith('/reservations/mine') ||
          path == '/api/v1/listings/$qrListingId/interactions') {
        return jsonBody(
          200,
          pageJson(
            denied
                ? []
                : [
                    qrParticipationJson(
                      kind: kind,
                      participantId: userJson['id']! as String,
                      status: completed ? 'completed' : 'accepted',
                      stage: stage,
                      completedAt: completed ? _now : null,
                      completionMethod: completed ? 'qr' : null,
                    ),
                  ],
          ),
        );
      }
      if (path == '/api/v1/listings/$qrListingId') {
        return jsonBody(200, {
          ...listingJson(
            id: qrListingId,
            author: qrOtherId,
            authorName: 'Аня Морозова',
            kind: kind,
            previewUrl: photo ? 'https://storage.test/lamp' : null,
          ),
          'title': 'Настольная лампа',
        });
      }
      if (path.endsWith('/university/cities')) {
        return jsonBody(200, qrCitiesJson);
      }
      if (path == '/api/v1/time') {
        return jsonBody(200, qrServerTimeJson(now: serverNow));
      }
      if (path == _endpoint) {
        return (issue ?? (_) => jsonBody(200, _issued()))(options);
      }
      if (path == '$_endpoint/confirm') return confirm!(options);
      return jsonBody(200, pageJson([]));
    });
  }

  final String kind;
  final bool denied;
  final bool photo;
  final adapter = FakeHttpAdapter(feed: pageJson([]));
  DateTime serverNow = _now;
  bool completed = false;
  String? stage;
  Reply? issue;
  Reply? confirm;

  Iterable<SentRequest> get issues =>
      adapter.sent.where((request) => request.path == _endpoint);
  Iterable<SentRequest> get checks =>
      adapter.sent.where((request) => request.path == '$_endpoint/confirm');

  Map<String, Object?> _issued({
    String action = 'complete',
    Duration ttl = const Duration(seconds: 14),
  }) => {
    'listing_id': qrListingId,
    'interaction_id': qrInteractionId,
    'presenter_id': userJson['id'],
    'code': _code,
    'action': action,
    'issued_at': _now.toIso8601String(),
    'expires_at': _now.add(ttl).toIso8601String(),
    'attempts_left': 4,
    'server_time': _now.toIso8601String(),
  };

  ResponseBody accept({bool handover = false}) {
    completed = !handover;
    if (handover) stage = 'issued';
    return jsonBody(200, {
      ...qrScanOutputJson(
        completedAt: _now,
        status: completed ? 'completed' : 'accepted',
      ),
      'stage': stage,
    });
  }
}

Future<GoRouter> _mount(
  WidgetTester tester,
  _Server server, {
  bool russian = false,
  MemoryImage? photo,
  QrCameraBuilder? camera,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(
      AppSettings(
        language: russian ? AppLanguage.russian : AppLanguage.english,
        themeMode: ThemeMode.dark,
      ),
    ),
    adapter: server.adapter,
    photoImageFactory: photo == null ? null : (_, {required cacheKey}) => photo,
    overrides: [
      confirmationStopwatchProvider.overrideWithValue(clock.stopwatch),
      qrCameraBuilderProvider.overrideWithValue(
        camera ??
            (_, _) {
              throw StateError('The manual route must not open the camera.');
            },
      ),
    ],
  );
  return container.read(appRouterProvider);
}

Future<void> _open(
  WidgetTester tester,
  GoRouter router, {
  bool presenting = false,
  QrAction action = QrAction.completion,
}) async {
  unawaited(
    router.push<void>(
      confirmationCodePath(
        qrListingId,
        qrInteractionId,
        presenting: presenting,
        action: action,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, [String code = _code]) async {
  await tester.enterText(_input, code);
  await tester.pump();
  await tester.tap(_check);
  await tester.pumpAndSettle();
}

void main() {
  for (final (size, russian) in [
    (const Size(390, 844), true),
    (const Size(1280, 800), false),
  ]) {
    testWidgets('desktop meeting and code entry at ${size.width}dp', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final l = russian ? AppLocalizationsRu() : AppLocalizationsEn();
        final server = _Server()
          ..confirm = (_) =>
              problemBody(409, 'confirmation_code_attempts_exceeded');
        final router = await _mount(
          tester,
          server,
          size: size,
          russian: russian,
        );
        unawaited(router.push<void>(_interaction));
        await tester.pumpAndSettle();

        expect(find.text(l.offlineQrHint), findsOneWidget);
        expect(
          find.byKey(const Key('qr-show-$qrInteractionId')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('qr-scan-$qrInteractionId')), findsNothing);
        final enter = find.text(l.confirmationCodeEnter);
        await tester.ensureVisible(enter);
        await tester.tap(enter);
        await tester.pumpAndSettle();
        expect(find.text(l.confirmationCodeScan), findsNothing);
        await _submit(tester);
        expect(find.text(l.confirmationCodeAttemptsExceeded), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets(
    'manual entry from the interaction preserves zeros and restores confirmed state',
    (tester) async {
      final server = _Server();
      server.confirm = (_) => server.accept();
      final router = await _mount(tester, server);
      unawaited(router.push<void>(_interaction));
      await tester.pumpAndSettle();
      final entry = find.text(_l.confirmationCodeEnter);
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();

      await _submit(tester);
      expect(server.checks.single.json, {'code': _code});
      expect(server.checks.single.headers[idempotencyKeyHeader], isNotEmpty);
      expect(find.textContaining(_l.qrScannerSuccess), findsOneWidget);
      expect(find.textContaining('UTC+3'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await _open(tester, router);
      expect(find.textContaining(_l.qrScannerSuccess), findsOneWidget);
      expect(server.checks, hasLength(1));
    },
  );

  testWidgets(
    'manual input waits for Android protection and restores editing on resume',
    (tester) async {
      final acknowledgement = Completer<bool>();
      final commands = mockConfirmationPrivacy(tester, acknowledgement);
      tester.platformDispatcher.brieflyShowPasswordTestValue = true;
      addTearDown(tester.platformDispatcher.resetBrieflyShowPassword);
      final semantics = tester.ensureSemantics();
      try {
        final server = _Server();
        server.confirm = (_) => server.accept();
        final router = await _mount(tester, server);
        await _open(tester, router);
        expect(commands, [true]);
        expect(_input, findsNothing);

        acknowledgement.complete(true);
        await tester.pumpAndSettle();
        await tester.enterText(_input, _code.substring(0, 5));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: _code,
            selection: TextSelection.collapsed(offset: 6),
          ),
        );
        await tester.pump();
        final field = tester.widget<TextField>(_input);
        final editable = find.descendant(
          of: _input,
          matching: find.byType(EditableText),
        );
        final state = tester.state<EditableTextState>(editable);
        expect(field.focusNode!.hasFocus, isTrue);
        expect(state.buildTextSpan().toPlainText().endsWith(_code[5]), isTrue);
        final reading = tester.getSemantics(editable).getSemanticsData();
        expect(reading.flagsCollection.isTextField, isTrue);
        expect(reading.value, '•' * _code.length);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();
        expect(_input, findsNothing);
        expect(field.focusNode!.hasFocus, isFalse);
        expect(commands, [true]);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(tester.state<EditableTextState>(editable), same(state));
        expect(field.focusNode!.hasFocus, isTrue);
        expect(field.controller!.text == _code, isTrue);
        expect(field.controller!.selection.baseOffset, _code.length);

        await tester.tap(_check);
        await tester.pumpAndSettle();
        expect(server.checks.single.json['code'] == _code, isTrue);
        expect(commands, [true, false]);
      } finally {
        if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
        }
        semantics.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('manual input stays unavailable if Android denies protection', (
    tester,
  ) async {
    final acknowledgement = Completer<bool>()..complete(false);
    final commands = mockConfirmationPrivacy(tester, acknowledgement);
    final router = await _mount(tester, _Server());
    await _open(tester, router);
    expect(commands, [true]);
    expect(_input, findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(commands, [true, false]);
  });

  testWidgets(
    'presenter uses the server TTL and hides the old code at expiry',
    (tester) async {
      final server = _Server()
        ..serverNow = _now.add(const Duration(seconds: 4));
      final router = await _mount(tester, server);
      await _open(tester, router, presenting: true);
      expect(server.issues.single.json, {'action': 'complete'});
      final digits = find.byType(ConfirmationCodeDigits);
      expect(
        tester.widget<ConfirmationCodeDigits>(digits).digits == _code,
        isTrue,
      );
      expect(find.bySemanticsLabel('0 0 4 2 1 9'), findsNothing);
      expect(find.textContaining('UTC+3'), findsOneWidget);
      expect(find.text(_l.confirmationCodeCountdown('00:10')), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await _open(tester, router, presenting: true);
      expect(server.issues, hasLength(1));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(digits, findsNothing);
      expect(find.text(_l.confirmationCodeEnded), findsOneWidget);
      await tester.tap(find.text(_l.confirmationCodeRenew));
      await tester.pumpAndSettle();
      expect(server.issues, hasLength(2));
      expect(
        server.issues.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
        hasLength(2),
      );
    },
  );

  testWidgets('presenter reads confirmation by the other participant', (
    tester,
  ) async {
    final server = _Server();
    final router = await _mount(tester, server);
    await _open(tester, router, presenting: true);
    expect(find.byType(ConfirmationCodeDigits), findsOneWidget);
    expect(find.textContaining(_l.qrScannerSuccess), findsNothing);

    server.completed = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmationCodeDigits), findsNothing);
    expect(find.textContaining(_l.qrScannerSuccess), findsOneWidget);
    expect(server.checks, isEmpty);
  });

  testWidgets('expired server response requests a fresh entry', (tester) async {
    final server = _Server()
      ..confirm = (_) => problemBody(409, 'confirmation_code_expired');
    await _open(tester, await _mount(tester, server));
    await _submit(tester);
    expect(find.text(_l.confirmationCodeExpired), findsOneWidget);
    expect(find.textContaining(_l.qrScannerSuccess), findsNothing);
    await tester.tap(find.text(_l.confirmationCodeEnterNew));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_input).controller!.text, isEmpty);
    expect(server.checks, hasLength(1));
  });

  testWidgets('wrong code can be corrected with a new idempotency key', (
    tester,
  ) async {
    final server = _Server();
    server.confirm = (_) => server.checks.last.json['code'] != _code
        ? problemBody(422, 'confirmation_code_invalid')
        : server.accept();
    await _open(tester, await _mount(tester, server));
    await _submit(tester, '999111');
    expect(find.text(_l.confirmationCodeInvalid), findsOneWidget);
    expect(find.textContaining(_l.qrScannerSuccess), findsNothing);
    await tester.tap(_check);
    await tester.pumpAndSettle();
    expect(server.checks, hasLength(2));
    expect(
      server.checks.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
      hasLength(1),
    );
    await _submit(tester);
    expect(
      server.checks.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
      hasLength(2),
    );
    expect(find.textContaining(_l.qrScannerSuccess), findsOneWidget);
  });

  testWidgets('exhausted attempts remain blocked after reopening the screen', (
    tester,
  ) async {
    final server = _Server()
      ..confirm = (_) =>
          problemBody(429, 'confirmation_code_attempts_exceeded');
    final router = await _mount(tester, server);
    await _open(tester, router);
    await _submit(tester);
    expect(find.text(_l.confirmationCodeAttemptsExceeded), findsOneWidget);
    expect(_check, findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    await _open(tester, router);
    expect(find.text(_l.confirmationCodeAttemptsExceeded), findsOneWidget);
    expect(_check, findsNothing);
    expect(server.checks, hasLength(1));
  });

  testWidgets('network retry after reopening reuses the body and key', (
    tester,
  ) async {
    final server = _Server();
    var online = false;
    server.confirm = (options) {
      if (!online) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return server.accept();
    };
    final router = await _mount(tester, server);
    await _open(tester, router);
    await _submit(tester);
    expect(find.text(_l.errorNetwork), findsWidgets);
    expect(find.textContaining(_l.qrScannerSuccess), findsNothing);
    expect(server.checks, isNotEmpty);
    router.pop();
    await tester.pumpAndSettle();
    await _open(tester, router);
    expect(tester.widget<TextField>(_input).controller!.text, _code);
    online = true;
    await tester.tap(_check);
    await tester.pumpAndSettle();
    expect(server.checks.length, greaterThan(1));
    expect(
      server.checks.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
      hasLength(1),
    );
    expect(server.checks.map((r) => r.json['code']).toSet(), {_code});
    expect(find.textContaining(_l.qrScannerSuccess), findsOneWidget);
  });

  testWidgets(
    'lost issue response reuses the key and does not display an expired replay',
    (tester) async {
      final server = _Server();
      var online = false;
      server.issue = (options) {
        if (!online) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return jsonBody(200, server._issued());
      };
      await _open(tester, await _mount(tester, server), presenting: true);
      expect(find.text(_l.errorNetwork), findsWidgets);
      online = true;
      server.serverNow = _now.add(const Duration(seconds: 20));
      await tester.tap(find.byKey(const Key('confirmation-code-issue')));
      await tester.pumpAndSettle();
      expect(server.issues.length, greaterThan(1));
      expect(
        server.issues.map((r) => r.headers[idempotencyKeyHeader]).toSet(),
        hasLength(1),
      );
      expect(find.text(_l.confirmationCodeEnded), findsOneWidget);
      expect(find.bySemanticsLabel('0 0 4 2 1 9'), findsNothing);
    },
  );

  testWidgets(
    'server rejection keeps confirmation unavailable to a non-participant',
    (tester) async {
      final server = _Server(denied: true);
      final router = await _mount(tester, server);
      await _open(tester, router);
      expect(find.text(_l.qrScannerNotParticipant), findsOneWidget);
      expect(_input, findsNothing);
      router.pop();
      await tester.pumpAndSettle();
      await _open(tester, router, presenting: true);
      expect(find.text(_l.qrScannerNotParticipant), findsOneWidget);
      expect(server.issues, isEmpty);
      expect(server.checks, isEmpty);
    },
  );

  testWidgets('both loan stages use the code action and the returned status', (
    tester,
  ) async {
    final server = _Server(kind: 'loan');
    server.issue = (_) => jsonBody(
      200,
      server._issued(
        action: server.stage == null ? 'loan_handover' : 'loan_return',
      ),
    );
    server.confirm = (_) => server.accept(handover: server.stage == null);
    final router = await _mount(tester, server);
    await _open(
      tester,
      router,
      presenting: true,
      action: QrAction.loanHandover,
    );
    expect(server.issues.single.json, {'action': 'loan_handover'});
    router.pop();
    await tester.pumpAndSettle();
    await _open(tester, router, action: QrAction.loanHandover);
    await _submit(tester);
    expect(find.textContaining(_l.loanQrHandoverDone), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await _open(tester, router, presenting: true, action: QrAction.loanReturn);
    expect(server.issues.last.json, {'action': 'loan_return'});
    router.pop();
    await tester.pumpAndSettle();
    await _open(tester, router, action: QrAction.loanReturn);
    await _submit(tester);
    expect(find.textContaining(_l.loanQrReturnDone), findsOneWidget);
  });

  testWidgets('switching from the scanner removes the camera route', (
    tester,
  ) async {
    final router = await _mount(
      tester,
      _Server(),
      camera: (_, _) => const SizedBox(key: Key('fake-camera')),
    );
    unawaited(router.push<void>(qrScanPath(qrListingId, qrInteractionId)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-camera')), findsOneWidget);
    await tester.tap(find.text(_l.confirmationCodeEnter));
    await tester.pumpAndSettle();
    expect(_input, findsOneWidget);
    expect(
      find.byKey(const Key('fake-camera'), skipOffstage: false),
      findsNothing,
    );
  });

  testWidgets(
    'manual entry works at 320dp with 200 percent text and the keyboard inset',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _Server();
      server.confirm = (_) => server.accept();
      final router = await _mount(tester, server, size: const Size(320, 640));
      await _open(tester, router);
      await tester.ensureVisible(_input);
      await tester.enterText(_input, _code);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pump();
      await tester.ensureVisible(_check);
      await tester.tap(_check);
      await tester.pumpAndSettle();
      expect(server.checks.single.json, {'code': _code});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dark mobile layout at an invalid code', (tester) async {
    final manrope = FontLoader('Manrope');
    for (final weight in [400, 500, 600, 700]) {
      manrope.addFont(
        rootBundle.load('assets/fonts/manrope/Manrope-$weight.ttf'),
      );
    }
    await manrope.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    // The existing CC0 desk-lamp fixture is also used by the discovery tests.
    final lamp = MemoryImage(
      File('test/features/listings/fixtures/desk_lamp.jpg').readAsBytesSync(),
    );
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: SizedBox()),
    );
    await tester.runAsync(
      () => precacheImage(lamp, tester.element(find.byType(SizedBox))),
    );
    final server = _Server(photo: true)
      ..confirm = (_) => problemBody(422, 'confirmation_code_invalid');
    await _open(
      tester,
      await _mount(tester, server, russian: true, photo: lamp),
    );
    await _submit(tester, '749218');
    expect(tester.widget<TextField>(_input).obscureText, isTrue);
    await expectLater(
      find.descendant(
        of: find.byType(ConfirmationCodeScreen),
        matching: find.byType(Scaffold),
      ),
      matchesGoldenFile('goldens/confirmation_code_invalid_dark.png'),
    );
  });
}

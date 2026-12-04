import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/core/router/listing_links.dart';
import 'package:campus/src/core/telegram/telegram_mini_app.dart';
import 'package:campus/src/features/listings/application/listings.dart';
import 'package:campus/src/features/listings/presentation/listing_poster_dialog.dart';
import 'package:campus/src/features/listings/presentation/listing_share_button.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zxing2/qrcode.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../telegram/telegram_mini_app_test.dart' show FakeTelegram;
import 'fixtures.dart';
import 'lesson_fixtures.dart' show citiesJson;

const _id = '01890a5d-ac96-774b-bcce-b302099a8057';
const _otherId = '01890a5d-ac96-774b-bcce-b302099a8059';
const _path = '/listings/$_id';
const _apiPath = '/api/v1$_path';

void main() {
  test('canonical HTTPS and Telegram links resolve to the same listing', () {
    final links = ListingLinks(
      domain: 'campus.example',
      telegramApp: Uri.parse('https://t.me/campus_bot/student'),
    );
    expect(links.web(_id).toString(), 'https://campus.example$_path');
    expect(
      links.telegram(_id).toString(),
      'https://t.me/campus_bot/student?startapp=listing_$_id',
    );
    expect(links.fromAppLink(links.web(_id)), _path);
    expect(links.fromAppLink(Uri.parse('https://other.example$_path')), isNull);
    expect(
      ListingLinks.fromTelegram(
        links.telegram(_id)!.queryParameters['startapp'],
      ),
      _path,
    );
    for (final value in [
      null,
      'listing_../../settings',
      'chat_$_id',
      'listing_${_id}x',
    ]) {
      expect(ListingLinks.fromTelegram(value), isNull);
    }
  });

  for (final android in [false, true]) {
    testWidgets(
      '${android ? 'Android cold' : 'Web'} link survives sign-in and profile setup',
      (tester) async {
        tester.platformDispatcher.defaultRouteNameTestValue = android
            ? ListingLinks.fromEnvironment().web(_id).toString()
            : _path;
        addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
        final adapter = FakeHttpAdapter(me: {...userJson, ...emptyProfileJson})
          ..route(
            (request) => switch (request.path) {
              _apiPath => jsonBody(200, listingJson(id: _id)),
              _ => _defaultReply(request.path),
            },
          );
        final container = await tester.pumpCampusApp(
          InMemorySettingsRepository(),
          adapter: adapter,
          secure: const {},
        );
        expect(_location(container), AppRoutes.signIn);
        expect(adapter.sent.where((r) => r.path == _apiPath), isEmpty);
        expect(find.text('A desk'), findsNothing);

        await container
            .read(authSessionProvider)
            .setToken(
              AuthToken(
                accessToken: 'access',
                refreshToken: testRefreshToken,
                expiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            );
        await tester.pumpAndSettle();
        expect(_location(container), AppRoutes.profileSetup);
        expect(adapter.sent.where((r) => r.path == _apiPath), isEmpty);

        adapter.me = {...userJson, ...filledProfileJson};
        container.invalidate(myProfileProvider);
        await tester.pumpAndSettle();
        expect(_location(container), AppRoutes.profileSetupPhoto);
        for (var step = 0; step < 2; step++) {
          await tester.tap(find.byKey(const Key('profile-step-skip')));
          await tester.pumpAndSettle();
        }
        expect(_location(container), _path);
        expect(find.text('A desk'), findsOneWidget);
      },
    );
  }

  testWidgets('a warm Android intent opens a second listing', (tester) async {
    final adapter = FakeHttpAdapter()
      ..route(
        (request) => switch (request.path) {
          _apiPath => jsonBody(200, listingJson(id: _id)),
          '/api/v1/listings/$_otherId' => jsonBody(200, {
            ...listingJson(id: _otherId),
            'title': 'Desk lamp',
          }),
          _ => _defaultReply(request.path),
        },
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: adapter,
    );
    for (final id in [_id, _otherId]) {
      final uri = ListingLinks.fromEnvironment().web(id);
      await tester.binding.handlePushRoute(uri.toString());
      await tester.pumpAndSettle();
      expect(_location(container), '/listings/$id');
    }
    expect(find.text('Desk lamp'), findsOneWidget);
    expect(find.text('A desk'), findsNothing);
  });

  testWidgets('a Telegram launch opens the intended listing', (tester) async {
    final telegram = FakeTelegram(startParameter: 'listing_$_id');
    addTearDown(telegram.dispose);
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: FakeHttpAdapter()
        ..route(
          (request) => request.path == _apiPath
              ? jsonBody(200, listingJson(id: _id))
              : _defaultReply(request.path),
        ),
      overrides: [telegramMiniAppProvider.overrideWithValue(telegram)],
    );
    expect(_location(container), _path);
    expect(find.text('A desk'), findsOneWidget);
  });

  for (final status in [403, 404]) {
    testWidgets('an inaccessible listing clears its title after HTTP $status', (
      tester,
    ) async {
      tester.platformDispatcher.defaultRouteNameTestValue = _path;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      var accessible = true;
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: FakeHttpAdapter()
          ..route(
            (request) => switch (request.path) {
              _apiPath when accessible => jsonBody(
                200,
                listingJson(id: _id, kind: 'skill'),
              ),
              _apiPath => problemBody(status, 'not_found'),
              _ => _defaultReply(request.path),
            },
          ),
      );
      expect(find.text('Guitar lessons'), findsOneWidget);

      accessible = false;
      container.invalidate(listingProvider(_id));
      await tester.pumpAndSettle();
      expect(find.text('Guitar lessons'), findsNothing);
      expect(
        find.textContaining('The listing is unavailable.'),
        findsOneWidget,
      );
      expect(find.byType(ListingShareButton), findsNothing);
    });
  }

  testWidgets('event poster exports a decodable PNG and a printable PDF', (
    tester,
  ) async {
    tester.platformDispatcher.defaultRouteNameTestValue = _path;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    late Completer<(ListingPosterFormat, Uint8List)> saved;
    await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: FakeHttpAdapter()
        ..route(
          (request) => request.path == _apiPath
              ? jsonBody(200, eventListingJson(id: _id))
              : _defaultReply(request.path),
        ),
      overrides: [
        listingPosterSaverProvider.overrideWithValue((format, bytes) async {
          saved.complete((format, bytes));
        }),
      ],
    );
    await tester.tap(find.byTooltip('Share'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Poster QR code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hall A'), findsWidgets);

    final png = await tester.runAsync(() async {
      saved = Completer();
      await tester.tap(find.text('Save PNG'));
      final (format, bytes) = await saved.future.timeout(
        const Duration(seconds: 5),
      );
      expect(format, ListingPosterFormat.png);
      return _decodeQr(bytes);
    });
    expect(png, ListingLinks.fromEnvironment().web(_id).toString());
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      saved = Completer();
      await tester.tap(find.text('Save printable PDF'));
      final (format, bytes) = await saved.future.timeout(
        const Duration(seconds: 5),
      );
      expect(format, ListingPosterFormat.pdf);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });
    await tester.pumpAndSettle();
  });
}

String _location(ProviderContainer container) => container
    .read(appRouterProvider)
    .routerDelegate
    .currentConfiguration
    .uri
    .path;

ResponseBody _defaultReply(String path) => switch (path) {
  '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
  '/api/v1/university/cities' => jsonBody(200, citiesJson),
  _ => problemBody(404, 'not_found'),
};

Future<String> _decodeQr(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final pixels = Int32List(image.width * image.height);
    for (var i = 0; i < pixels.length; i++) {
      pixels[i] = data.getUint32(i * 4) >> 8;
    }
    final source = RGBLuminanceSource(image.width, image.height, pixels);
    return QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text;
  } finally {
    image.dispose();
    codec.dispose();
  }
}

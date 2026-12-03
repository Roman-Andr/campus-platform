import 'dart:async';
import 'dart:convert';

import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/router/app_router.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:campus/src/features/public_profile/data/public_profile_api.dart';
import 'package:campus/src/features/public_profile/presentation/public_profile_screen.dart';
import 'package:campus/src/features/qr/application/qr_providers.dart';
import 'package:campus/src/features/qr/domain/base64url.dart';
import 'package:campus/src/features/qr/domain/qr_document.dart';
import 'package:campus/src/features/qr/presentation/meeting_qr_code.dart';
import 'package:campus/src/features/qr/presentation/qr_camera.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';
import '../listings/fixtures.dart';
import '../public_profile/public_profile_fixtures.dart';
import '../qr/fixtures.dart';

const _claims = {
  'claim_id': 'claim',
  'kind': 'dormitory',
  'area_id': 'dorm-dubki',
};
const _holderId = otherUserId;
const _rosterPath = '/api/v1/affiliations/dormitory/dorm-dubki/members';
const _holderClaims = '/api/v1/affiliations/users/$_holderId';
const _codePath = '/api/v1/affiliations/me/dormitory/code';
final _headman = <String, Object?>{
  ...userJson,
  ...filledProfileJson,
  'dormitory_affiliation': 'confirmed',
  'roles': [
    {'role': 'headman', 'dormitory_id': 'dorm-dubki', 'faculty_id': null},
  ],
};

FakeHttpAdapter _adapter({Map<String, Object?>? me}) =>
    FakeHttpAdapter(me: me ?? _headman, feed: pageJson([]));

void main() {
  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(binding.platformDispatcher.clearLocalesTestValue);
  });

  testWidgets('profile shows both states and routes to verification guidance', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final server = _adapter(me: {..._headman, 'faculty_affiliation': 'expired'})
      ..route(
        (options) => options.path.endsWith('/token/refresh')
            ? jsonBody(200, tokensJson(1))
            : jsonBody(200, {'items': <Object?>[]}),
      );
    final container = await tester.pumpCampusApp(
      InMemorySettingsRepository(),
      adapter: server,
    );
    container.read(appRouterProvider).go(AppRoutes.profile);
    await tester.pumpAndSettle();
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('Verification expired'), findsOneWidget);
    await tester.tap(find.text('Faculty'));
    await tester.pumpAndSettle();
    expect(find.textContaining('official list'), findsOneWidget);
    expect(find.text('Show code to headman'), findsOneWidget);
  });

  testWidgets(
    'the code signs server bytes and rotates at the supplied expiry',
    (tester) async {
      var issuance = 0;
      final issued = DateTime.utc(2040, 1, 2);
      final server =
          _adapter(
            me: {
              ..._headman,
              'dormitory_affiliation': 'claimed',
              'roles': const [],
            },
          )..route((request) {
            switch (request.path) {
              case '/api/v1/auth/token/refresh':
                return jsonBody(200, tokensJson(1));
              case '/api/v1/me/device-key':
                return jsonBody(
                  200,
                  qrDeviceKeyJson(
                    publicKey:
                        SentRequest(request).json['public_key']! as String,
                  ),
                );
              case _codePath:
                // Deliberately use a different lifetime and a skewed server clock.
                final payload = base64UrlNoPadding(
                  utf8.encode(
                    jsonEncode({
                      'v': 1,
                      'purpose': 'affiliation',
                      'key_id': qrKeyId,
                      'issued_at': issued.toIso8601String(),
                      'nonce': ++issuance,
                    }),
                  ),
                );
                return jsonBody(200, {
                  'payload': payload,
                  'expires_at': issued
                      .add(const Duration(seconds: 8))
                      .toIso8601String(),
                });
              default:
                return jsonBody(200, {'items': <Object?>[]});
            }
          });
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [
          deviceKeyStoreProvider.overrideWithValue(InMemoryDeviceKeyStore()),
        ],
      );
      unawaited(
        container
            .read(appRouterProvider)
            .push(AppRoutes.affiliationCodeOf(AreaKind.dormitory)),
      );
      await tester.pumpAndSettle();

      QrScanDocument shown() =>
          tester.widget<MeetingQrCode>(find.byType(MeetingQrCode)).document;
      final first = shown();
      final registered = server.sent.firstWhere(
        (r) => r.path == '/api/v1/me/device-key',
      );
      final key = tryBase64UrlDecode(registered.json['public_key']! as String)!;
      expect(
        await Ed25519().verify(
          tryBase64UrlDecode(first.payload)!,
          signature: Signature(
            tryBase64UrlDecode(first.signature)!,
            publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
          ),
        ),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(shown().payload, isNot(first.payload));
      expect(issuance, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'headman sees the holder before confirming and can rescan errors',
    (tester) async {
      var outcome = 'forbidden';
      final raw = QrScanDocument(
        payload: base64UrlNoPadding(
          utf8.encode('{"v":1,"purpose":"affiliation"}'),
        ),
        signature: base64UrlNoPadding(List.filled(64, 0)),
      ).encode();
      final server = _adapter()
        ..route(
          (request) => switch (request.path) {
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            '/api/v1/university/dormitories' => jsonBody(200, {
              'items': [
                {
                  'id': 'dorm-dubki',
                  'city_id': 'city-moscow',
                  'city_timezone': 'Europe/Moscow',
                  'code': 'dubki',
                  'name': 'Dubki residence',
                },
              ],
            }),
            '/api/v1/affiliations/scan' =>
              outcome == 'forbidden'
                  ? problemBody(403, 'forbidden')
                  : jsonBody(200, {
                      ..._claims,
                      'state': 'claimed',
                      'user_id': _holderId,
                      'first_name': 'Alex',
                      'last_name': 'Student',
                      'photo': null,
                    }),
            '/api/v1/affiliations/confirm' =>
              outcome == 'qr_expired'
                  ? problemBody(409, 'qr_expired')
                  : jsonBody(200, {..._claims, 'state': 'confirmed'}),
            _ => jsonBody(200, {'items': <Object?>[]}),
          },
        );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [
          qrCameraBuilderProvider.overrideWithValue(
            (_, detect) => TextButton(
              onPressed: () => detect(raw),
              child: const Text('Camera scan'),
            ),
          ),
        ],
      );
      unawaited(
        container.read(appRouterProvider).push(AppRoutes.affiliationScan),
      );
      await tester.pumpAndSettle();

      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Camera scan');
      expect(
        find.text('Only the headman of this area can perform this action.'),
        findsOneWidget,
      );
      await tap('Scan another code');
      outcome = 'qr_expired';
      await tap('Camera scan');
      expect(find.text('Alex Student'), findsOneWidget);
      expect(find.semantics.byLabel(RegExp('Alex Student')), findsOne);
      expect(find.text('Dubki residence'), findsOneWidget);
      expect(find.textContaining('student ID'), findsOneWidget);
      const confirmPath = '/api/v1/affiliations/confirm';
      expect(server.sent.where((r) => r.path == confirmPath), isEmpty);

      await tap('I confirm');
      expect(find.textContaining('The code has expired'), findsOneWidget);
      outcome = 'confirmed';
      await tap('I confirm');
      expect(find.text('Verified'), findsOneWidget);
      final attempts = server.sent.where((r) => r.path == confirmPath).toList();
      expect(attempts, hasLength(2));
      expect(attempts.first.headers['Idempotency-Key'], isNotEmpty);
      expect(
        attempts.last.headers['Idempotency-Key'],
        attempts.first.headers['Idempotency-Key'],
      );
      expect(attempts.last.json, jsonDecode(raw));
    },
  );

  testWidgets(
    'headman pages through the roster and revokes from the member profile',
    (tester) async {
      var revoked = false;
      final server = _adapter()
        ..route(
          (request) => switch (request.path) {
            '/api/v1/auth/token/refresh' => jsonBody(200, tokensJson(1)),
            _rosterPath when request.queryParameters['cursor'] == 'next' =>
              jsonBody(
                200,
                pageJson([
                  {
                    'id': 'second-member',
                    'first_name': 'Second',
                    'last_name': 'Member',
                  },
                ]),
              ),
            _rosterPath => jsonBody(
              200,
              pageJson([
                if (revoked)
                  {
                    'id': 'second-member',
                    'first_name': 'Second',
                    'last_name': 'Member',
                  }
                else
                  {
                    'id': _holderId,
                    'first_name': 'Alex',
                    'last_name': 'Student',
                  },
              ], next: revoked ? null : 'next'),
            ),
            _holderClaims => jsonBody(200, [
              if (!revoked) {..._claims, 'state': 'confirmed'},
            ]),
            '$_holderClaims/claim/revoke' => () {
              revoked = true;
              return jsonBody(200, {
                ..._claims,
                'decision_id': 'decision',
                'state': 'revoked',
              });
            }(),
            _ => jsonBody(200, {'items': <Object?>[]}),
          },
        );
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
        overrides: [
          publicProfileApiProvider.overrideWithValue(FakePublicProfileApi()),
        ],
      );
      final router = container.read(appRouterProvider)..go(AppRoutes.profile);
      await tester.pumpAndSettle();
      final roster = find.text('Verified members');
      await Scrollable.ensureVisible(tester.element(roster), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(roster);
      await tester.pumpAndSettle();
      expect(find.text('Alex Student'), findsOneWidget);
      expect(find.text('Second Member'), findsNothing);
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Second Member'), findsOneWidget);
      expect(
        server.sent.lastWhere((r) => r.path == _rosterPath).query['cursor'],
        'next',
      );

      await tester.tap(find.text('Alex Student'));
      await tester.pumpAndSettle();
      expect(find.byType(PublicProfileScreen), findsOneWidget);
      final revoke = find.text('Revoke verification');
      await tester.scrollUntilVisible(
        revoke,
        150,
        scrollable: find
            .descendant(
              of: find.byType(PublicProfileScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(tester.element(revoke), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(revoke);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Revoke verification'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enter a reason for revocation.'), findsOneWidget);
      expect(revoked, isFalse);

      await tester.enterText(find.byType(TextFormField), '  Moved out  ');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Revoke verification'),
      );
      await tester.pumpAndSettle();
      expect(revoked, isTrue);
      expect(find.text('Revoke verification'), findsNothing);
      final request = server.sent.singleWhere(
        (r) => r.path.endsWith('/revoke'),
      );
      expect(request.json, {'reason': 'Moved out'});
      expect(request.headers['Idempotency-Key'], isNotEmpty);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Alex Student'), findsNothing);
      expect(find.text('Second Member'), findsOneWidget);
    },
  );

  testWidgets(
    'a confirmed student without a headman role cannot open the roster',
    (tester) async {
      final server = _adapter(me: {..._headman, 'roles': const []});
      server.route(
        (request) => request.path.endsWith('/token/refresh')
            ? jsonBody(200, tokensJson(1))
            : jsonBody(200, {'items': <Object?>[]}),
      );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
      );
      unawaited(
        container.read(appRouterProvider).push(AppRoutes.affiliationRoster),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Only the headman of this area can perform this action.'),
        findsOneWidget,
      );
      expect(
        server.sent.where((request) => request.path.endsWith('/members')),
        isEmpty,
      );
    },
  );

  testWidgets(
    'a formerly confirmed feed locks after a server-side revocation',
    (tester) async {
      final server = FakeHttpAdapter(
        me: _headman,
        feed: pageJson([
          {...listingJson(), 'title': 'Residence feed item'},
        ]),
      );
      final container = await tester.pumpCampusApp(
        InMemorySettingsRepository(),
        adapter: server,
      );
      await tester.tap(find.byKey(const Key('feed-filters-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('feed-filter-area')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dormitory').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('feed-filters-apply')));
      await tester.pumpAndSettle();
      expect(find.text('Residence feed item'), findsOneWidget);
      expect(server.sent.any((r) => r.query['area'] == 'dormitory'), isTrue);

      server.me = {..._headman, 'dormitory_affiliation': 'revoked'};
      container.invalidate(myProfileProvider);
      await tester.pumpAndSettle();
      expect(find.text('Residence feed item'), findsNothing);
      await tester.tap(find.text('How to verify'));
      await tester.pumpAndSettle();
      expect(find.text('Verification revoked'), findsOneWidget);
      expect(find.text('Show code to headman'), findsNothing);
    },
  );
}

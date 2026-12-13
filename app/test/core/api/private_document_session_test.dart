import 'package:campus/src/core/api/interceptors.dart';
import 'package:campus/src/core/api/private_document_request.dart';
import 'package:campus/src/core/auth/auth_session.dart' show securityExtra;
import 'package:campus/src/core/auth/auth_token.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_api.dart';

void main() {
  const token = AuthToken(accessToken: 'original');
  const replacement = AuthToken(accessToken: 'other-login');
  const limits = PrivateDocumentRequest(
    maxRequestBytes: 0,
    maxResponseBytes: 10,
  );

  Options private() => Options(
    extra: {
      securityExtra: true,
      privateDocumentRequestExtra: limits,
      ...SessionAccessInterceptor.bindSession(token.sessionIdentity),
    },
  );

  for (final scenario in ['missing', 'rotation', 'logout']) {
    test(
      'strict request rejects $scenario after auth, legacy still works',
      () async {
        AuthToken? active = token;
        final backend = FakeHttpAdapter()..reply(200, {});
        final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
          ..httpClientAdapter = backend;
        addTearDown(dio.close);
        final access = SessionAccessInterceptor(
          currentToken: () => active,
          onBlocked: (_, _) async {},
        );
        dio.interceptors.addAll([
          access,
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.extra.containsKey(privateDocumentRequestExtra)) {
                if (scenario == 'rotation') {
                  active = replacement;
                  request.headers['Authorization'] = 'Bearer other-login';
                }
                if (scenario == 'logout') active = null;
              }
              handler.next(request);
            },
          ),
          InterceptorsWrapper(onRequest: access.verifyAuthorization),
        ]);

        await expectLater(
          dio.get<Object?>('/private', options: private()),
          throwsA(
            isA<DioException>().having(
              (error) => error.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        expect(backend.sent, isEmpty);
        await dio.get<Object?>(
          '/legacy',
          options: Options(extra: {securityExtra: true}),
        );
        expect(backend.sent.single.path, '/legacy');
      },
    );
  }

  test(
    'rotation during strict consent-required response never opens the UI',
    () async {
      AuthToken? active = token;
      final backend = FakeHttpAdapter()
        ..route((_) {
          active = replacement;
          return problemBody(403, 'consent_required');
        });
      final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
        ..httpClientAdapter = backend;
      addTearDown(dio.close);
      var prompts = 0;
      final access = SessionAccessInterceptor(
        currentToken: () => active,
        onBlocked: (_, _) async {},
      );
      dio.interceptors.addAll([
        access,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            request.headers['Authorization'] = 'Bearer original';
            handler.next(request);
          },
        ),
        InterceptorsWrapper(onRequest: access.verifyAuthorization),
        ConsentInterceptor(dio, () async {
          prompts++;
          return false;
        }, currentToken: () => active),
      ]);

      await expectLater(
        dio.get<Object?>('/private', options: private()),
        throwsA(
          isA<DioException>().having(
            (error) => error.response?.statusCode,
            'status',
            403,
          ),
        ),
      );
      expect(backend.sent, hasLength(1));
      expect(prompts, 0);
    },
  );
}

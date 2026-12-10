import 'dart:convert';
import 'dart:io';

import 'package:campus/main.dart' as app;
import 'package:campus/src/core/telemetry/error_reporting.dart';
import 'package:campus/src/core/telemetry/error_reporting_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reports a controlled error and keeps sign-in usable offline', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bodies = <String>[];
    final subscription = server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      request.response
        ..statusCode = 200
        ..write('{}');
      await request.response.close();
    });
    addTearDown(() async {
      await Sentry.close();
      await server.close(force: true);
      await subscription.cancel();
    });

    await app.main();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sign-in-email')), findsOneWidget);
    expect(Sentry.isEnabled, isFalse);
    expect(
      await initializeErrorReporting(
        ErrorReportingConfig(
          dsn: 'http://publickey@127.0.0.1:${server.port}/1',
          environment: 'android-smoke',
          release: 'campus-android@smoke+294',
        ),
      ),
      isTrue,
    );
    expect(
      PlatformDispatcher.instance.onError!(
        StateError('fixture-private-android'),
        StackTrace.current,
      ),
      isTrue,
    );
    for (var frame = 0; frame < 50 && bodies.isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(bodies, hasLength(1));
    final event =
        jsonDecode(bodies.single.split('\n').last) as Map<String, Object?>;
    expect(event['environment'], 'android-smoke');
    expect(event['release'], 'campus-android@smoke+294');
    expect(bodies.single, isNot(contains('fixture')));
    await server.close(force: true);
    await Sentry.captureException(StateError('fixture-private-offline'));
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'invalid');
    await tester.tap(find.byKey(const Key('sign-in-get-code')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sign-in-email')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

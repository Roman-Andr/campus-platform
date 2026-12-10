import 'dart:convert';

import 'package:campus/src/core/telemetry/error_reporting.dart';
import 'package:campus/src/core/telemetry/error_reporting_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../helpers/test_app.dart';
import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('build metadata supplies environment and version with build number', () {
    final config = ErrorReportingConfig.fromEnvironment(
      PackageInfo(
        appName: 'Campus',
        packageName: 'test',
        version: '1.2.3',
        buildNumber: '45',
      ),
    );
    expect(config.dsn, isEmpty);
    expect(config.environment, 'development');
    expect(config.release, 'campus-android@1.2.3+45');
    expect(config.maxPending, 4);
    expect(config.maxEventsPerMinute, 10);
    expect(config.timeout, const Duration(seconds: 3));
  });

  testWidgets('empty or invalid DSN leaves the app and handlers unchanged', (
    tester,
  ) async {
    androidTarget();
    final flutter = FlutterError.onError;
    final async = PlatformDispatcher.instance.onError;
    for (final dsn in [
      '',
      'not a DSN',
      'https://errors.example.invalid/1',
      'https://publickey:secret@errors.example.invalid/1',
      'http://publickey@errors.example.invalid/1',
      'https://publickey@errors.example.invalid/1?token=secret',
    ]) {
      expect(
        await initializeErrorReporting(
          ErrorReportingConfig(dsn: dsn, release: reportingConfig.release),
        ),
        isFalse,
      );
      expect(FlutterError.onError, same(flutter));
      expect(PlatformDispatcher.instance.onError, same(async));
    }
    await tester.pumpCampusApp(InMemorySettingsRepository());
    expect(find.text('Nothing here yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('shell-profile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-settings')), findsOneWidget);
  });

  test('does not enable reporting on desktop targets', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(await initializeErrorReporting(reportingConfig), isFalse);
    expect(Sentry.isEnabled, isFalse);
  });

  test('the SDK pipeline accepts an error', () async {
    androidTarget();
    final collector = _Collector();
    expect(
      await initializeErrorReporting(reportingConfig, transport: collector),
      isTrue,
    );
    addTearDown(Sentry.close);
    expect(Sentry.isEnabled, isTrue);
    final id = await Sentry.captureException(
      StateError('fixture-private-direct'),
    );
    expect(id, isNot(const SentryId.empty()));
    expect(collector.events, hasLength(1));
  });

  testWidgets('captures Flutter and async errors without private data', (
    tester,
  ) async {
    androidTarget();
    final collector = _Collector();
    final flutter = FlutterError.onError;
    final async = PlatformDispatcher.instance.onError;
    var previousAsyncCalls = 0;
    PlatformDispatcher.instance.onError = (_, _) {
      previousAsyncCalls++;
      return false;
    };
    addTearDown(() => PlatformDispatcher.instance.onError = async);
    expect(
      await initializeErrorReporting(reportingConfig, transport: collector),
      isTrue,
    );
    addTearDown(Sentry.close);
    await Sentry.configureScope((scope) async {
      await scope.setUser(SentryUser(email: 'fixture.student@example.invalid'));
      await scope.setContexts('offline_queue', {'qr': 'fixture-private-qr'});
    });
    await Sentry.addBreadcrumb(Breadcrumb(message: 'fixture-private-message'));

    await tester.pumpWidget(const _BrokenWidget());
    expect(tester.takeException(), isA<StateError>());
    await tester.pumpAndSettle();
    expect(collector.events, hasLength(1));
    final event = collector.events.single;
    final json = jsonEncode(event.toJson());
    expect(json, contains('FlutterError'));
    expect(json, contains('StateError'));
    expect(json, isNot(contains('fixture')));
    expect(event.release, reportingConfig.release);
    expect(event.environment, reportingConfig.environment);
    expect(event.user, isNull);
    expect(event.breadcrumbs, isNull);

    expect(
      PlatformDispatcher.instance.onError!(
        StateError('fixture-private-async'),
        StackTrace.current,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(collector.events, hasLength(2));
    expect(
      collector.events.last.exceptions!.single.mechanism!.type,
      'PlatformDispatcher.onError',
    );
    expect(
      jsonEncode(collector.events.last.toJson()),
      isNot(contains('fixture')),
    );
    expect(previousAsyncCalls, 1);
    await Sentry.close();
    expect(FlutterError.onError, same(flutter));
  });

  testWidgets('a delivery failure does not block navigation or recurse', (
    tester,
  ) async {
    androidTarget();
    final collector = _Collector(fail: true);
    expect(
      await initializeErrorReporting(reportingConfig, transport: collector),
      isTrue,
    );
    addTearDown(Sentry.close);
    await tester.pumpCampusApp(InMemorySettingsRepository());
    expect(find.text('Nothing here yet'), findsOneWidget);
    expect(
      PlatformDispatcher.instance.onError!(
        StateError('outage'),
        StackTrace.current,
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const Key('shell-profile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-settings')), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(collector.events, hasLength(1));
  });
}

void androidTarget() {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
}

class _Collector implements Transport {
  _Collector({this.fail = false});

  final bool fail;
  final events = <SentryEvent>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    final event = envelope.items.single.originalObject! as SentryEvent;
    events.add(event);
    if (fail) throw StateError('Collector unavailable');
    return event.eventId;
  }
}

class _BrokenWidget extends StatelessWidget {
  const _BrokenWidget();

  @override
  Widget build(BuildContext context) =>
      throw StateError('fixture-private-widget');
}

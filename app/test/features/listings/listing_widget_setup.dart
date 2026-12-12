import 'dart:async';

import 'package:campus/src/core/router/app_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Locale;

import '../../helpers/fake_api.dart';
import '../../helpers/test_app.dart';

void setListingTestEnglish(WidgetTester tester) {
  tester.platformDispatcher.localesTestValue = const [Locale('en')];
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
}

Future<ProviderContainer> openListingTestRoute(
  WidgetTester tester,
  FakeHttpAdapter adapter,
  String path, {
  List<Override> overrides = const [],
}) async {
  final container = await tester.pumpCampusApp(
    InMemorySettingsRepository(),
    adapter: adapter,
    overrides: overrides,
  );
  unawaited(container.read(appRouterProvider).push(path));
  await tester.pumpAndSettle();
  return container;
}

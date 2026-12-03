import 'dart:async';

import 'package:campus/src/features/qr/presentation/confirmation_privacy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exercises the Android privacy gate with a delayed native acknowledgement.
List<bool> mockConfirmationPrivacy(
  WidgetTester tester,
  Completer<bool> acknowledgement,
) {
  debugUseAndroidConfirmationPrivacy = true;
  const channel = MethodChannel('campus/confirmation_privacy');
  final commands = <bool>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) {
    expect(call.method, 'protect');
    final enable = call.arguments as bool;
    commands.add(enable);
    return enable ? acknowledgement.future : Future.value(true);
  });
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
    debugUseAndroidConfirmationPrivacy = false;
  });
  return commands;
}

import 'package:dio/dio.dart';
import 'package:dio_smart_retry/dio_smart_retry.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';

/// Shared by visible translation controls so a chat needs one availability read.
final translationAvailableProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final auth = ref.watch(authStatusProvider.select((status) => status.value));
  if (auth != AuthenticationStatus.authenticated ||
      ref.watch(accountRestrictionProvider.select((value) => value != null))) {
    return false;
  }
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  final cancel = CancelToken();
  ref.onDispose(lifecycle.dispose);
  ref.onDispose(cancel.cancel);
  final usage = await ref
      .watch(campusApiProvider)
      .ai
      .getMyAiUsage(cancelToken: cancel);
  return usage.translationAvailable;
}, retry: (_, _) => null);

Future<String> translateText(
  CampusApi api,
  TranslationRequest request,
  CancelToken cancel,
) async {
  final output = await api.ai.translateUserText(
    body: request,
    cancelToken: cancel,
    options: Options(extra: {readOnlyRequest: true})..disableRetry = true,
  );
  return output.text;
}

/// Offer translation only when the text has a dominant foreign alphabet.
bool needsTranslation(String text, String language) {
  final withoutLinks = text.replaceAll(_linksOrContacts, '');
  final cyrillic = _cyrillic.allMatches(withoutLinks).length;
  final latin = _latin.allMatches(withoutLinks).length;
  return switch (language) {
    'en' => cyrillic > latin,
    'ru' => latin > cyrillic,
    _ => false,
  };
}

final _linksOrContacts = RegExp(
  r'https?://\S+|\S+@\S+|@[\p{L}\p{N}_]+',
  unicode: true,
);
final _cyrillic = RegExp(r'\p{Script=Cyrillic}', unicode: true);
final _latin = RegExp(r'\p{Script=Latin}', unicode: true);

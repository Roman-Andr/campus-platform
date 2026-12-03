import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';
import '../../settings/application/settings_controller.dart';

/// Current texts are fetched again when the interface language changes.
final documentsProvider = FutureProvider.autoDispose<List<DocumentOutput>>((
  ref,
) {
  ref.watch(settingsControllerProvider.select((s) => s.value?.language));
  return ref.watch(campusApiProvider).consents.getDocuments();
});

/// Load the effective decision each time settings are opened: another
/// device or a newly published optional version may have changed it.
final consentStatusProvider = FutureProvider.autoDispose<bool>(
  (ref) async => (await ref.watch(campusApiProvider).profile.getMe())
      .crossBorderTransferAllowed,
);

typedef ConsentHistorySnapshot = ({
  PageConsentHistoryEntry page,
  bool busy,
  Object? pageError,
});

final consentHistoryProvider =
    AsyncNotifierProvider.autoDispose<ConsentHistory, ConsentHistorySnapshot>(
      ConsentHistory.new,
      retry: (_, _) => null,
    );

class ConsentHistory extends AsyncNotifier<ConsentHistorySnapshot> {
  late CancelToken _cancel;

  @override
  Future<ConsentHistorySnapshot> build() async {
    final auth = ref.watch(authStatusProvider.select((status) => status.value));
    final cancel = _cancel = CancelToken();
    ref.onDispose(cancel.cancel);
    if (auth != AuthenticationStatus.authenticated) {
      throw const CancelledFailure();
    }
    final page = await ref
        .watch(campusApiProvider)
        .consents
        .getConsentHistory(cancelToken: cancel);
    return (page: page, busy: false, pageError: null);
  }

  Future<void> more() async {
    final current = state.asData?.value;
    final cursor = current?.page.nextPage;
    if (current == null || current.busy || cursor == null) return;
    final cancel = _cancel;
    final api = ref.read(campusApiProvider).consents;
    state = AsyncData((page: current.page, busy: true, pageError: null));
    try {
      final next = await api.getConsentHistory(
        cursor: cursor,
        cancelToken: cancel,
      );
      if (cancel.isCancelled) return;
      state = AsyncData((
        page: PageConsentHistoryEntry(
          items: [...current.page.items, ...next.items],
          nextPage: next.nextPage,
        ),
        busy: false,
        pageError: null,
      ));
    } on Object catch (error) {
      if (!cancel.isCancelled) {
        state = AsyncData((page: current.page, busy: false, pageError: error));
      }
    }
  }
}

/// A single gate shared by concurrent requests rejected by the server.
final consentGateProvider = NotifierProvider<ConsentGate, bool>(
  ConsentGate.new,
);

class ConsentGate extends Notifier<bool> {
  Completer<bool>? _pending;

  @override
  bool build() {
    ref.onDispose(() => _pending?.complete(false));
    return false;
  }

  Future<bool> require() {
    if (_pending == null) {
      ref.invalidate(documentsProvider);
      _pending = Completer<bool>();
      state = true;
    }
    return _pending!.future;
  }

  void finish({required bool accepted}) {
    final pending = _pending;
    _pending = null;
    state = false;
    pending?.complete(accepted);
  }
}

List<String> requiredDocumentIds(List<DocumentOutput> documents) => [
  for (final document in documents)
    if (document.required2) document.id,
];

DocumentOutput? crossBorderDocument(List<DocumentOutput> documents) {
  for (final document in documents) {
    if (document.kind == DocumentKind.crossBorderTransfer) return document;
  }
  return null;
}

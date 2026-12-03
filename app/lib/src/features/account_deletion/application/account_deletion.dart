import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/auth/auth_session.dart';

final accountDeletionProvider =
    AsyncNotifierProvider.autoDispose<AccountDeletion, AccountDeletionStatus?>(
      AccountDeletion.new,
    );

class AccountDeletion extends AsyncNotifier<AccountDeletionStatus?> {
  MutationKeys _keys = MutationKeys();

  @override
  Future<AccountDeletionStatus?> build() async {
    final auth = ref.watch(authStatusProvider).value;
    _keys = MutationKeys();
    if (auth != AuthenticationStatus.authenticated) return null;
    return ref.watch(campusApiProvider).accountDeletion.getMyAccountDeletion();
  }

  Future<void> request() => _change(cancel: false);

  Future<void> cancel() => _change(cancel: true);

  Future<void> _change({required bool cancel}) async {
    final storage = ref.read(authStorageProvider);
    final identity = storage.current?.sessionIdentity;
    final api = ref.read(campusApiProvider).accountDeletion;
    final keys = _keys;
    final intent = cancel ? 'cancel-deletion' : 'schedule-deletion';
    final options = Options(headers: {idempotencyKeyHeader: keys.of(intent)});
    final result = cancel
        ? await api.cancelMyAccountDeletion(options: options)
        : await api.deleteMyAccount(options: options);
    keys.done(intent);
    if (ref.mounted && identical(identity, storage.current?.sessionIdentity)) {
      state = AsyncData(result);
    }
  }
}

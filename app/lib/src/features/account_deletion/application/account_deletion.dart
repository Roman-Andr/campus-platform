import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_session.dart';

final accountDeletionProvider =
    AsyncNotifierProvider.autoDispose<AccountDeletion, AccountDeletionStatus?>(
      AccountDeletion.new,
    );

class AccountDeletion extends AsyncNotifier<AccountDeletionStatus?> {
  @override
  Future<AccountDeletionStatus?> build() async {
    final auth = ref.watch(authStatusProvider).value;
    if (auth != AuthenticationStatus.authenticated) return null;
    return ref.watch(campusApiProvider).accountDeletion.getMyAccountDeletion();
  }

  Future<void> request() => _change(cancel: false);

  Future<void> cancel() => _change(cancel: true);

  Future<void> _change({required bool cancel}) async {
    final storage = ref.read(authStorageProvider);
    final identity = storage.current?.sessionIdentity;
    final api = ref.read(campusApiProvider).accountDeletion;
    final result = cancel
        ? await api.cancelMyAccountDeletion()
        : await api.deleteMyAccount();
    if (ref.mounted && identical(identity, storage.current?.sessionIdentity)) {
      state = AsyncData(result);
    }
  }
}

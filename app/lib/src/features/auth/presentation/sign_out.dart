import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure_message.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/l10n/l10n.dart';

Future<bool> signOut(BuildContext context, AuthService auth) async {
  try {
    await auth.signOut();
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(apiFailureMessage(context.l10n, error))),
      );
    }
    return false;
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_config.dart';
import '../../../core/api/client_info.dart';
import '../../../core/api/client_update.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';
import '../application/update_check.dart';

/// Shown instead of the app once the server stops supporting this
/// version; offers the download page of the new one (ТЗ п. 4.6).
class UpdateRequiredScreen extends ConsumerStatefulWidget {
  const UpdateRequiredScreen({super.key});

  @override
  ConsumerState<UpdateRequiredScreen> createState() =>
      _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends ConsumerState<UpdateRequiredScreen> {
  var _opening = false;
  var _failed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final version = ref.watch(clientInfoProvider).version;
    final minVersion = ref.watch(clientUpdateRequiredProvider)?.minVersion;
    final check = ref.watch(updateCheckProvider);
    final checking = check == UpdateCheckStatus.checking;
    final checkNotice = switch (check) {
      UpdateCheckStatus.unsupported => l10n.updateCheckUnsupported,
      UpdateCheckStatus.offline => l10n.errorNetwork,
      UpdateCheckStatus.failed => l10n.updateCheckFailed,
      UpdateCheckStatus.idle || UpdateCheckStatus.checking => null,
    };
    return PopScope(
      canPop: false,
      child: FlowScaffold(
        title: l10n.updateTitle,
        icon: Icons.system_update_outlined,
        automaticallyImplyLeading: false,
        footer: [
          BusyAction(
            label: l10n.updateDownload,
            busy: _opening,
            onPressed: _download,
          ),
          Semantics(
            liveRegion: checking,
            child: OutlinedButton(
              onPressed: checking
                  ? null
                  : ref.read(updateCheckProvider.notifier).check,
              child: Text(checking ? l10n.updateChecking : l10n.updateRecheck),
            ),
          ),
        ],
        children: [
          FormSection(
            title: l10n.updateInstalledVersion(version),
            child: Text(
              minVersion == null
                  ? l10n.updateBody
                  : l10n.updateBodyVersion(minVersion),
            ),
          ),
          if (_failed)
            InlineNotice(
              message: l10n.updateDownloadFailed,
              tone: NoticeTone.error,
            ),
          if (checkNotice != null)
            InlineNotice(message: checkNotice, tone: NoticeTone.warning),
        ],
      ),
    );
  }

  Future<void> _download() async {
    setState(() {
      _opening = true;
      _failed = false;
    });
    final opened = await launchUrl(
      ref.read(apiConfigProvider).downloadUrl,
      mode: LaunchMode.externalApplication,
    ).then((ok) => ok, onError: (Object _) => false);
    if (!mounted) return;
    setState(() {
      _opening = false;
      _failed = !opened;
    });
  }
}

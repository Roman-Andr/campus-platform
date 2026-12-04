import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/design_system/components/components.dart';
import '../../../../core/l10n/l10n.dart';
import '../../application/service_listing_draft.dart';
import '../../data/item_draft_store.dart';
import 'draft_autosave.dart';

class ServiceEditorEntry extends ConsumerStatefulWidget {
  const ServiceEditorEntry({
    required this.entry,
    required this.builder,
    super.key,
  });

  final String entry;
  final Widget Function(ServiceListingDraft?) builder;

  @override
  ConsumerState<ServiceEditorEntry> createState() => _ServiceEditorEntryState();
}

class _ServiceEditorEntryState extends ConsumerState<ServiceEditorEntry> {
  final _route = Object();

  @override
  Widget build(BuildContext context) {
    final provider = itemDraftSessionProvider((widget.entry, _route));
    return ref
        .watch(provider)
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (_, _) => Scaffold(
            appBar: AppBar(leading: const BackButton()),
            body: InlineNotice(
              message: context.l10n.itemDraftReadFailed,
              tone: NoticeTone.error,
              action: TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(context.l10n.errorRetry),
              ),
            ),
          ),
          data: (session) => KeyedSubtree(
            key: ValueKey(session?.$1),
            child: widget.builder(
              session == null
                  ? null
                  : ServiceListingDraft(
                      ref.read(itemDraftStoreProvider),
                      session.$1,
                      widget.entry,
                      session.$2,
                    ),
            ),
          ),
        );
  }
}

class ServiceDraftNotice extends StatelessWidget {
  const ServiceDraftNotice({
    required this.draft,
    required this.online,
    required this.busy,
    required this.onDiscard,
    super.key,
  });

  final ServiceListingDraft? draft;
  final bool online;
  final bool busy;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final local = draft;
    if (local?.expired == true) {
      return InlineNotice(
        message: l.serviceDraftRetryExpired,
        tone: NoticeTone.warning,
        action: TextButton(
          onPressed: busy ? null : onDiscard,
          child: Text(l.itemDraftDiscard),
        ),
      );
    }
    if (local?.pending != null) {
      return InlineNotice(message: l.serviceDraftRetryPending);
    }
    if (local?.saved == true) {
      return InlineNotice(
        message: l.serviceDraftOnDevice,
        action: TextButton(
          onPressed: busy ? null : onDiscard,
          child: Text(l.itemDraftDiscard),
        ),
      );
    }
    if (!online) {
      return InlineNotice(
        message: local == null ? l.serviceEditOffline : l.serviceDraftOffline,
      );
    }
    return const SizedBox.shrink();
  }
}

Future<bool> confirmDiscardServiceDraft(BuildContext context) async {
  final l = context.l10n;
  return await showCampusDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.itemDraftDiscard),
          content: Text(l.serviceDraftDiscardBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(l.itemEditorKeepEditing),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(l.itemDraftDiscard),
            ),
          ],
        ),
      ) ==
      true;
}

mixin ServiceEditorDraftActions<W extends ConsumerStatefulWidget>
    on ConsumerState<W> {
  ServiceListingDraft? get localDraft;
  Map<String, Object?> draftForm();

  final _autosave = DraftAutosave<String>((a, b) => a == b);

  void observeServiceDraft() {
    final draft = localDraft;
    if (busy || draft == null || draft.pending != null) return;
    final form = draftForm();
    _autosave.observe(jsonEncode(form), () => draft.save(form), () {
      if (mounted) {
        setState(() => errorMessage = context.l10n.itemDraftWriteFailed);
      }
    });
  }

  bool busy = false;
  String? errorMessage;
  Map<String, String> fieldErrors = {};

  Future<void> saveServiceDraft() => _changeLocalDraft(discard: false);

  Future<void> discardServiceDraft() => _changeLocalDraft(discard: true);

  Future<void> _changeLocalDraft({required bool discard}) async {
    final draft = localDraft;
    if (busy || draft == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (discard && !await confirmDiscardServiceDraft(context)) return;
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      errorMessage = null;
    });
    try {
      if (discard) {
        await draft.discard();
      } else {
        await draft.save(draftForm());
      }
      if (mounted) Navigator.of(context).pop();
    } on ServiceDraftWriteFailure {
      if (mounted) {
        setState(() => errorMessage = context.l10n.itemDraftWriteFailed);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

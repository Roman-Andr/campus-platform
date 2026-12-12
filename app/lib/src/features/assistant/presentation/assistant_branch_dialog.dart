import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_failure_message.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/l10n/l10n.dart';
import 'assistant_bookmarks.dart';

Future<String?> showAssistantBranchDialog(
  BuildContext context, {
  required Object owner,
  required CancelToken sourceSession,
  required Future<String?> Function(String? title, CancelToken cancel) create,
}) => showCampusDialog<String>(
  context: context,
  builder: (_) => _AssistantBranchDialog(
    owner: owner,
    sourceSession: sourceSession,
    create: create,
  ),
);

class _AssistantBranchDialog extends ConsumerStatefulWidget {
  const _AssistantBranchDialog({
    required this.owner,
    required this.sourceSession,
    required this.create,
  });

  final Object owner;
  final CancelToken sourceSession;
  final Future<String?> Function(String? title, CancelToken cancel) create;

  @override
  ConsumerState<_AssistantBranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends ConsumerState<_AssistantBranchDialog> {
  final _title = TextEditingController();
  final _cancel = CancelToken();
  bool _busy = false;
  Object? _error;

  bool get _active =>
      mounted &&
      !_cancel.isCancelled &&
      !widget.sourceSession.isCancelled &&
      identical(widget.owner, assistantBookmarkOwner(ref));

  @override
  void initState() {
    super.initState();
    ref.listenManual(authStatusProvider, (_, _) {
      if (!_active) _cancel.cancel();
    });
  }

  @override
  void dispose() {
    _cancel.cancel();
    _title.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_active || ModalRoute.isCurrentOf(context) != true) return;
    final title = _title.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.create(title.isEmpty ? null : title, _cancel);
      if (!mounted || !_active) return;
      if (result == null) {
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      } else if (ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(result);
      }
    } on Object catch (error) {
      if (_active) setState(() => _error = error);
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(authStatusProvider);
    return FutureBuilder(
      future: widget.sourceSession.whenCancel,
      builder: (context, _) {
        if (_active) return _content(context);
        final route = ModalRoute.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route != null && route.isActive) {
            route.navigator?.removeRoute(route);
          }
        });
        return const SizedBox.shrink();
      },
    );
  }

  Widget _content(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.assistantBranch),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.assistantBranchHelp),
          TextField(
            controller: _title,
            enabled: !_busy,
            maxLength: 120,
            decoration: InputDecoration(labelText: l10n.assistantBranchTitle),
          ),
          if (_error case final error?)
            InlineNotice(
              message: apiFailureMessage(l10n, error),
              tone: NoticeTone.error,
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.consentCancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.assistantBranchCreate),
        ),
      ],
    );
  }
}

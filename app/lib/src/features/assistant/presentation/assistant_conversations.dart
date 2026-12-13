import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../data/assistant_conversation_api.dart';

typedef AssistantConversationChoice = ({String? id, bool deleted});

class AssistantConversations extends ConsumerStatefulWidget {
  const AssistantConversations({this.currentId, this.deleteCurrent, super.key});

  final String? currentId;
  final Future<void> Function(String id, String key)? deleteCurrent;

  @override
  ConsumerState<AssistantConversations> createState() =>
      _AssistantConversationsState();
}

class _AssistantConversationsState
    extends ConsumerState<AssistantConversations> {
  final _search = TextEditingController();
  final _cancel = CancelToken();
  final _keys = MutationKeys();
  final _rows = <AssistantConversationOutput>[];
  String _query = '';
  String? _next;
  bool _busy = true;
  Object? _error;

  AssistantConversationApi get _api =>
      ref.read(assistantConversationApiProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({String? cursor}) => _run(() => _fetch(cursor: cursor));

  Future<void> _fetch({String? cursor}) async {
    final page = await _api.list(
      _cancel,
      query: _query.isEmpty ? null : _query,
      cursor: cursor,
    );
    if (!mounted) return;
    setState(() {
      if (cursor == null) _rows.clear();
      _rows.addAll(page.items);
      _next = page.nextPage;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitSearch(String value) async {
    if (_busy) return;
    setState(() {
      _query = value.trim();
      _rows.clear();
      _next = null;
    });
    await _load();
  }

  void _select(AssistantConversationOutput row) => Navigator.of(context)
      .pop<AssistantConversationChoice>((
        id: row.isDefault ? null : row.id,
        deleted: false,
      ));

  Future<void> _create() => _run(() async {
    const intent = 'create';
    final result = await _api.create(_keys.of(intent), _cancel);
    if (!mounted) return;
    _keys.done(intent);
    _select(result);
  });

  Future<void> _rename(AssistantConversationOutput row) async {
    final title = await showCampusDialog<String>(
      context: context,
      builder: (_) => _ConversationTitle(initial: row.title),
    );
    if (!mounted || title == null || title == row.title) return;
    final intent = 'rename:${row.id}:$title';
    await _run(() async {
      await _api.rename(row.id, title, _keys.of(intent), _cancel);
      _keys.done(intent);
      if (mounted) await _fetch();
    });
  }

  Future<void> _delete(AssistantConversationOutput row) async {
    final confirmed = await showCampusDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.assistantConversationDelete),
        content: Text(context.l10n.assistantConversationDeleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.consentCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.assistantConversationDelete),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final intent = 'delete:${row.id}';
    await _run(() async {
      final deleteCurrent = widget.deleteCurrent;
      if (row.id == widget.currentId && deleteCurrent != null) {
        await deleteCurrent(row.id, _keys.of(intent));
      } else {
        await _api.delete(row.id, _keys.of(intent), _cancel);
      }
      _keys.done(intent);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (row.id == widget.currentId) {
        Navigator.of(context)
            .pop<AssistantConversationChoice>((id: null, deleted: true));
      } else {
        await _fetch();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Dialog(
      child: SizedBox(
        width: CampusGeometry.readingWidth,
        height: MediaQuery.sizeOf(context).height * .72,
        child: Padding(
          padding: CampusSpace.page,
          child: Column(
            spacing: CampusSpace.sm,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.assistantConversations,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _create,
                    child: Text(l10n.assistantConversationNew),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: l10n.consentCancel,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                controller: _search,
                enabled: !_busy,
                maxLength: 120,
                textInputAction: TextInputAction.search,
                onSubmitted: _submitSearch,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: l10n.assistantConversationSearch,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: l10n.assistantConversationSearch,
                    onPressed: _busy ? null : () => _submitSearch(_search.text),
                  ),
                ),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?)
                InlineNotice(
                  message: apiFailureMessage(l10n, error),
                  tone: NoticeTone.error,
                  action: TextButton(
                    onPressed: _busy ? null : _load,
                    child: Text(l10n.errorRetry),
                  ),
                ),
              Expanded(
                child: !_busy && _error == null && _rows.isEmpty
                    ? Center(child: Text(l10n.assistantConversationEmpty))
                    : ListView(
                        children: [
                          for (final row in _rows)
                            ListTile(
                              selected: row.id == widget.currentId,
                              title: Text(
                                row.title ??
                                    (row.isDefault
                                        ? l10n.assistantConversationDefault
                                        : l10n.assistantConversationUntitled),
                              ),
                              onTap: _busy ? null : () => _select(row),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _rename(row),
                                    tooltip: l10n.assistantConversationRename,
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  if (!row.isDefault)
                                    IconButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _delete(row),
                                      tooltip: l10n.assistantConversationDelete,
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                ],
                              ),
                            ),
                          if (_next case final cursor?)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _load(cursor: cursor),
                              child: Text(l10n.assistantConversationMore),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConversationTitle extends StatefulWidget {
  const _ConversationTitle({this.initial});
  final String? initial;

  @override
  State<_ConversationTitle> createState() => _ConversationTitleState();
}

class _ConversationTitleState extends State<_ConversationTitle> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String title) {
    if (title.trim().isNotEmpty) Navigator.of(context).pop(title.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.assistantConversationRename),
      content: TextField(
        controller: _controller,
        maxLength: 120,
        autofocus: true,
        onSubmitted: _submit,
        decoration: InputDecoration(labelText: l10n.assistantConversationName),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.consentCancel),
        ),
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty
                ? null
                : () => _submit(value.text),
            child: Text(l10n.assistantConversationSave),
          ),
        ),
      ],
    );
  }
}

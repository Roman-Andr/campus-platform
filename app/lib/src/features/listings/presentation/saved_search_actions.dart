import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Visibility;

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../domain/feed.dart';
import '../domain/saved_search.dart';

final savedSearchesProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(campusApiProvider).savedSearches.listSavedSearches(),
  retry: (_, _) => null,
);

enum _FeedAction { save, open }

class SavedSearchActions extends ConsumerWidget {
  const SavedSearchActions({
    required this.filters,
    required this.area,
    required this.items,
    required this.query,
    super.key,
  });

  final FeedFilters? filters;
  final Visibility area;
  final bool items;
  final String Function() query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return PopupMenuButton<_FeedAction>(
      icon: const Icon(Icons.bookmark_border),
      tooltip: l.savedSearchesTitle,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _FeedAction.save,
          enabled: filters != null,
          child: Text(l.savedSearchSave),
        ),
        PopupMenuItem(
          value: _FeedAction.open,
          child: Text(l.savedSearchesTitle),
        ),
      ],
      onSelected: (action) async {
        if (action == _FeedAction.open) {
          await context.push(AppRoutes.savedSearches);
          return;
        }
        final filters = this.filters;
        if (filters == null) return;
        final q = query();
        final selection = savedSearchFilters(
          area: area,
          items: items,
          selection: (filters: filters, query: q.isEmpty ? null : q),
        );
        final name = await askSavedSearchName(
          context,
          title: l.savedSearchSave,
        );
        if (name == null || !context.mounted) return;
        try {
          await ref
              .read(campusApiProvider)
              .savedSearches
              .createSavedSearch(
                body: SavedSearchInput(name: name, filters: selection),
              );
          if (!context.mounted) return;
          ref.invalidate(savedSearchesProvider);
          showSavedSearchMessage(context, l.savedSearchSaved);
        } on Object catch (error) {
          if (!context.mounted) return;
          showSavedSearchMessage(context, apiFailureMessage(l, error));
        }
      },
    );
  }
}

void showSavedSearchMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<String?> askSavedSearchName(
  BuildContext context, {
  required String title,
  String initialName = '',
}) => showDialog<String>(
  context: context,
  builder: (_) => _SearchNameDialog(title: title, initialName: initialName),
);

class _SearchNameDialog extends StatefulWidget {
  const _SearchNameDialog({required this.title, required this.initialName});

  final String title;
  final String initialName;

  @override
  State<_SearchNameDialog> createState() => _SearchNameDialogState();
}

class _SearchNameDialogState extends State<_SearchNameDialog> {
  late String name = widget.initialName.trim();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    void submit() => Navigator.pop(context, name);
    return AlertDialog(
      title: Text(widget.title),
      content: TextFormField(
        autofocus: true,
        initialValue: widget.initialName,
        maxLength: 120,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(labelText: l.savedSearchName),
        onChanged: (value) => setState(() => name = value.trim()),
        onFieldSubmitted: (_) {
          if (name.isNotEmpty) submit();
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: name.isEmpty ? null : submit,
          child: Text(l.profileSave),
        ),
      ],
    );
  }
}

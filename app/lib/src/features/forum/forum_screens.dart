import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/api/mutation_keys.dart';
import '../../core/l10n/l10n.dart';
import '../communities/publication_reaction_dialog.dart';
import '../complaints/presentation/complaint_form.dart';
import '../discussion_summary/discussion_summary.dart';

const forumPath = '/forum';
const _pageSize = 30;
String forumTopicPath(String id) =>
    '$forumPath/topics/${Uri.encodeComponent(id)}';

final forumSectionsProvider = FutureProvider.autoDispose((ref) async {
  return (await ref.watch(campusApiProvider).forum.listForumSections()).items;
});

typedef _TopicPage = ({String? section, String query, int offset});
final _topics = FutureProvider.autoDispose.family((ref, _TopicPage page) async {
  final api = ref.watch(campusApiProvider).forum;
  if (page.section case final String id) {
    return (await api.listForumTopics(
      sectionId: id,
      offset: page.offset,
      limit: _pageSize,
    )).items;
  }
  return (await api.searchForum(
    q: page.query,
    offset: page.offset,
    limit: _pageSize,
  )).items;
});

final _topic = FutureProvider.autoDispose.family((ref, String id) {
  return ref.watch(campusApiProvider).forum.readForumTopic(topicId: id);
});

typedef _CommentPage = ({String topic, int offset});
final _comments = FutureProvider.autoDispose.family((
  ref,
  _CommentPage page,
) async {
  return (await ref
          .watch(campusApiProvider)
          .forum
          .listForumComments(
            topicId: page.topic,
            offset: page.offset,
            limit: _pageSize,
          ))
      .items;
});

String _sectionName(AppLocalizations l, SectionOutput section) =>
    l.localeName.startsWith('ru') ? section.nameRu : section.name;

Future<void> openForumDraft(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String body,
}) async {
  final section = await showDialog<SectionOutput>(
    context: context,
    builder: (context) => const _ForumDraftSection(),
  );
  if (section == null || !context.mounted) return;
  final api = ref.read(campusApiProvider).forum;
  final created = await _editor<TopicOutput>(
    context,
    context.l10n.forumNewTopic,
    withTitle: true,
    initialTitle: title,
    initialBody: body,
    save: (title, body, options) => api.createForumTopic(
      sectionId: section.id,
      body: TopicInput(title: title, body: body),
      options: options,
    ),
  );
  if (created == null || !context.mounted) return;
  ref.invalidate(_topics);
  await context.push(forumTopicPath(created.id));
}

class _ForumDraftSection extends ConsumerWidget {
  const _ForumDraftSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final sections = ref.watch(forumSectionsProvider);
    return SimpleDialog(
      title: Text(l.campusReferenceChooseSection),
      children: sections.when(
        loading: () => [const Center(child: CircularProgressIndicator())],
        error: (error, _) => [
          _LoadError(error, () => ref.invalidate(forumSectionsProvider)),
        ],
        data: (sections) {
          final writable = sections.where((section) => section.canCreate);
          return [
            if (writable.isEmpty) ListTile(title: Text(l.forumEmptySections)),
            for (final section in writable)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, section),
                child: Text(_sectionName(l, section)),
              ),
          ];
        },
      ),
    );
  }
}

class ForumScreen extends ConsumerStatefulWidget {
  const ForumScreen({super.key});

  @override
  ConsumerState<ForumScreen> createState() => _ForumScreenState();
}

class _ForumScreenState extends ConsumerState<ForumScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final sections = ref.watch(forumSectionsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.forumTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: l.forumSearch,
              ),
              onSubmitted: (value) => setState(() => _query = value.trim()),
            ),
          ),
          Expanded(
            child: _query.isNotEmpty
                ? _Topics(key: ValueKey(_query), query: _query)
                : sections.when(
                    loading: _loading,
                    error: (error, _) => _LoadError(
                      error,
                      () => ref.invalidate(forumSectionsProvider),
                    ),
                    data: (items) => ListView(
                      children: [
                        if (items.isEmpty)
                          ListTile(title: Text(l.forumEmptySections)),
                        for (final section in items)
                          ListTile(
                            leading: const Icon(Icons.forum_outlined),
                            title: Text(_sectionName(l, section)),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => context.push(
                              '$forumPath/sections/${section.id}',
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class ForumSectionScreen extends ConsumerWidget {
  const ForumSectionScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final section = ref
        .watch(forumSectionsProvider)
        .value
        ?.where((item) => item.id == id)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(section == null ? l.forumTitle : _sectionName(l, section)),
      ),
      floatingActionButton: section?.canCreate == true
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: Text(l.forumNewTopic),
              onPressed: () async {
                final api = ref.read(campusApiProvider).forum;
                final created = await _editor<TopicOutput>(
                  context,
                  l.forumNewTopic,
                  withTitle: true,
                  save: (title, body, options) => api.createForumTopic(
                    sectionId: id,
                    body: TopicInput(title: title, body: body),
                    options: options,
                  ),
                );
                if (!context.mounted || created == null) return;
                ref.invalidate(_topics);
                await context.push(forumTopicPath(created.id));
              },
            )
          : null,
      body: _Topics(section: id),
    );
  }
}

class _Topics extends ConsumerStatefulWidget {
  const _Topics({this.section, this.query = '', super.key});
  final String? section;
  final String query;

  @override
  ConsumerState<_Topics> createState() => _TopicsState();
}

class _TopicsState extends ConsumerState<_Topics> {
  int _offset = 0;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = _topics((
      section: widget.section,
      query: widget.query,
      offset: _offset,
    ));
    return ref
        .watch(provider)
        .when(
          loading: _loading,
          error: (error, _) =>
              _LoadError(error, () => ref.invalidate(provider)),
          data: (items) => ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              if (items.isEmpty) ListTile(title: Text(l.forumEmptyTopics)),
              for (final topic in items)
                ListTile(
                  leading: Icon(
                    topic.pinnedUntil == null
                        ? Icons.chat_bubble_outline
                        : Icons.push_pin_outlined,
                  ),
                  title: Text(topic.title),
                  subtitle: Text(
                    [
                      _flags(l, topic),
                      topic.body,
                    ].where((value) => value.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => context.push(forumTopicPath(topic.id)),
                ),
              _Pagination(
                offset: _offset,
                more: items.length == _pageSize,
                change: (offset) => setState(() => _offset = offset),
              ),
            ],
          ),
        );
  }
}

String _flags(AppLocalizations l, TopicOutput topic) => [
  if (topic.solved) l.forumSolved,
  if (topic.closed) l.forumClosed,
  if (topic.status == PostStatus.hidden) l.forumHidden,
].join(' · ');

class ForumTopicScreen extends ConsumerStatefulWidget {
  const ForumTopicScreen({required this.id, super.key});
  final String id;

  @override
  ConsumerState<ForumTopicScreen> createState() => _ForumTopicScreenState();
}

class _ForumTopicScreenState extends ConsumerState<ForumTopicScreen> {
  final _keys = MutationKeys();
  bool _busy = false;
  int _offset = 0;

  void _refresh() {
    ref.invalidate(_topic(widget.id));
    ref.invalidate(_topics);
    ref.invalidate(_comments);
  }

  Future<void> _change(
    String intent,
    Future<void> Function(Options options) action, {
    bool leave = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(Options(headers: {'Idempotency-Key': _keys.of(intent)}));
      _keys.done(intent);
      if (!mounted) return;
      _refresh();
      if (leave) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(forumPath);
        }
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(apiFailureMessage(context.l10n, error))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _writeComment({
    CommentOutput? replyTo,
    CommentOutput? edit,
  }) async {
    final l = context.l10n;
    final api = ref.read(campusApiProvider).forum;
    final result = await _editor<CommentOutput>(
      context,
      edit == null ? l.forumReply : l.forumEditReply,
      initialBody: edit?.body ?? '',
      save: (_, body, options) => edit == null
          ? api.createForumComment(
              topicId: widget.id,
              body: ReplyInput(body: body, parentId: replyTo?.id),
              options: options,
            )
          : api.editForumComment(
              topicId: widget.id,
              commentId: edit.id,
              body: CommentInput(body: body),
              options: options,
            ),
    );
    if (mounted && result != null) _refresh();
  }

  Future<void> _editTopic(TopicOutput topic) async {
    final api = ref.read(campusApiProvider).forum;
    final result = await _editor<TopicOutput>(
      context,
      context.l10n.forumEditTopic,
      withTitle: true,
      initialTitle: topic.title,
      initialBody: topic.body,
      save: (title, body, options) => api.editForumTopic(
        topicId: topic.id,
        body: TopicInput(title: title, body: body),
        options: options,
      ),
    );
    if (mounted && result != null) _refresh();
  }

  Future<void> _setFlags(TopicFlags flags) =>
      _change('flags:${flags.toJson()}', (options) async {
        await ref
            .read(campusApiProvider)
            .forum
            .setForumTopicFlags(
              topicId: widget.id,
              body: flags,
              options: options,
            );
      });

  Future<void> _pin(TopicOutput topic) async {
    if (topic.pinnedUntil != null) {
      await _setFlags(const TopicFlags(unpin: true));
      return;
    }
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: context.l10n.forumPinUntil,
      firstDate: now,
      lastDate: DateTime(now.year + 5, now.month, now.day),
      initialDate: now.add(const Duration(days: 1)),
    );
    if (!mounted || day == null) return;
    await _setFlags(
      TopicFlags(pinnedUntil: DateTime(day.year, day.month, day.day + 1)),
    );
  }

  Future<bool> _confirmDelete() async {
    final l = context.l10n;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l.forumConfirmDelete),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.communityCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l.communityDelete),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _hide(ComplaintTargetType type, String id) async {
    final l = context.l10n;
    final reason = await _editor<String>(
      context,
      l.communityHide,
      bodyLabel: l.communityHideReason,
      save: (_, reason, _) async => reason,
    );
    if (!mounted || reason == null) return;
    await _change('hide:$id:$reason', (options) async {
      await ref
          .read(campusApiProvider)
          .moderationSanctions
          .temporarilyHideContent(
            targetType: type,
            targetId: id,
            body: HideInput(reason: reason),
            options: options,
          );
    }, leave: id == widget.id);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final provider = _topic(widget.id);
    return Scaffold(
      appBar: AppBar(title: Text(l.forumTitle)),
      body: ref
          .watch(provider)
          .when(
            loading: _loading,
            error: (error, _) =>
                _LoadError(error, () => ref.invalidate(provider)),
            data: _discussion,
          ),
    );
  }

  Widget _discussion(TopicOutput topic) {
    final l = context.l10n;
    final flags = _flags(l, topic);
    final provider = _comments((topic: topic.id, offset: _offset));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(topic.title, style: Theme.of(context).textTheme.headlineSmall),
        if (flags.isNotEmpty) Text(flags),
        if (topic.pinnedUntil != null)
          Text(
            l.forumPinUntilDate(
              MaterialLocalizations.of(context)
                  .formatShortDate(topic.pinnedUntil!.toLocal()),
            ),
          ),
        const SizedBox(height: 12),
        SelectableText(topic.body),
        if (topic.editedAt != null) Text(l.communityEdited),
        Wrap(
          spacing: 8,
          children: [
            if (topic.status == PostStatus.published)
              DiscussionSummaryButton(
                key: ValueKey(topic.id),
                objectId: topic.id,
                source: SummarySource.forumTopic,
              ),
            if (topic.status == PostStatus.published)
              _action(
                l.publicationReactionsTitle,
                () => openPublicationReactions<TopicOutput>(
                  context: context,
                  ref: ref,
                  publicationId: topic.id,
                  source: _topic(topic.id),
                  stillPresent: (current) =>
                      current.id == topic.id &&
                      current.status == PostStatus.published,
                ),
              ),
            if (topic.canEdit)
              _action(l.forumEditTopic, () => _editTopic(topic)),
            if (topic.canDelete)
              _action(l.communityDelete, () async {
                if (await _confirmDelete() && mounted) {
                  await _change(
                    'delete:${topic.id}',
                    (options) => ref
                        .read(campusApiProvider)
                        .forum
                        .deleteForumTopic(topicId: topic.id, options: options),
                    leave: true,
                  );
                }
              }),
            if (topic.canSolve)
              _action(
                topic.solved ? l.forumUnsolve : l.forumSolve,
                () => _setFlags(TopicFlags(solved: !topic.solved)),
              ),
            if (topic.canClose && (!topic.closed || topic.canPin))
              _action(
                topic.closed ? l.forumReopen : l.forumClose,
                () => _setFlags(TopicFlags(closed: !topic.closed)),
              ),
            if (topic.canPin)
              _action(
                topic.pinnedUntil == null ? l.forumPin : l.forumUnpin,
                () => _pin(topic),
              ),
            if (topic.canHide)
              _action(
                l.communityHide,
                () => _hide(ComplaintTargetType.publication, topic.id),
              ),
            if (topic.status == PostStatus.published && !topic.canEdit)
              _action(
                l.forumReport,
                () => openComplaintForm(
                  context,
                  type: ComplaintTargetType.publication,
                  id: topic.id,
                ),
              ),
          ],
        ),
        if (topic.status == PostStatus.published) ...[
          const Divider(),
          Text(l.forumReplies, style: Theme.of(context).textTheme.titleLarge),
          if (topic.canReply)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: _busy ? null : _writeComment,
                child: Text(l.forumReply),
              ),
            ),
          ...ref
              .watch(provider)
              .when(
                loading: () => [_loading()],
                error: (error, _) => [
                  _LoadError(error, () => ref.invalidate(provider)),
                ],
                data: (items) => [
                  if (items.isEmpty) ListTile(title: Text(l.forumEmptyReplies)),
                  for (final item in items) _reply(topic, item),
                  _Pagination(
                    offset: _offset,
                    more: items.length == _pageSize,
                    change: (offset) => setState(() => _offset = offset),
                  ),
                ],
              ),
        ],
      ],
    );
  }

  Widget _reply(TopicOutput topic, CommentOutput item) {
    final l = context.l10n;
    final published = item.status == PostStatus.published;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: item.parentId == null ? 0 : 20,
        top: 8,
      ),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.authorName case final String name)
                Text(name, style: Theme.of(context).textTheme.titleSmall),
              if (item.parentId != null)
                Text(
                  item.quote ?? l.forumQuoteUnavailable,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              SelectableText(item.body ?? l.forumDeletedReply),
              if (published && topic.acceptedCommentId == item.id)
                Text(l.forumAcceptedReply),
              if (item.status == PostStatus.hidden) Text(l.forumHidden),
              if (item.editedAt != null) Text(l.communityEdited),
              Wrap(
                spacing: 8,
                children: [
                  if (published && topic.canReply && item.parentId == null)
                    _action(l.forumReply, () => _writeComment(replyTo: item)),
                  if (published &&
                      topic.canSolve &&
                      item.parentId == null &&
                      topic.acceptedCommentId != item.id)
                    _action(
                      l.forumAcceptReply,
                      () => _setFlags(TopicFlags(acceptedCommentId: item.id)),
                    ),
                  if (item.canEdit)
                    _action(l.forumEditReply, () => _writeComment(edit: item)),
                  if (item.canDelete)
                    _action(l.communityDelete, () async {
                      if (await _confirmDelete() && mounted) {
                        await _change(
                          'delete:${item.id}',
                          (options) => ref
                              .read(campusApiProvider)
                              .forum
                              .deleteForumComment(
                                topicId: topic.id,
                                commentId: item.id,
                                options: options,
                              ),
                        );
                      }
                    }),
                  if (item.canHide)
                    _action(
                      l.communityHide,
                      () => _hide(ComplaintTargetType.comment, item.id),
                    ),
                  if (published && !item.canEdit)
                    _action(
                      l.forumReport,
                      () => openComplaintForm(
                        context,
                        type: ComplaintTargetType.comment,
                        id: item.id,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(String label, VoidCallback action) =>
      TextButton(onPressed: _busy ? null : action, child: Text(label));
}

Widget _loading() => const Center(child: CircularProgressIndicator());

class _LoadError extends StatelessWidget {
  const _LoadError(this.error, this.retry);
  final Object error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(apiFailureMessage(context.l10n, error)),
    trailing: IconButton(
      onPressed: retry,
      icon: const Icon(Icons.refresh),
      tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
    ),
  );
}

class _Pagination extends StatelessWidget {
  const _Pagination({
    required this.offset,
    required this.more,
    required this.change,
  });
  final int offset;
  final bool more;
  final ValueChanged<int> change;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      if (offset > 0)
        TextButton(
          onPressed: () => change(offset - _pageSize),
          child: Text(context.l10n.forumPreviousPage),
        ),
      if (more)
        TextButton(
          onPressed: () => change(offset + _pageSize),
          child: Text(context.l10n.forumNextPage),
        ),
    ],
  );
}

typedef _Save<T> = Future<T> Function(
  String title,
  String body,
  Options options,
);

Future<T?> _editor<T>(
  BuildContext context,
  String label, {
  bool withTitle = false,
  String initialTitle = '',
  String initialBody = '',
  String? bodyLabel,
  required _Save<T> save,
}) => showDialog<T>(
  context: context,
  builder: (_) => _Editor(
    label: label,
    withTitle: withTitle,
    initialTitle: initialTitle,
    initialBody: initialBody,
    bodyLabel: bodyLabel,
    save: save,
  ),
);

class _Editor<T> extends StatefulWidget {
  const _Editor({
    required this.label,
    required this.withTitle,
    required this.initialTitle,
    required this.initialBody,
    required this.bodyLabel,
    required this.save,
  });

  final String label;
  final bool withTitle;
  final String initialTitle;
  final String initialBody;
  final String? bodyLabel;
  final _Save<T> save;

  @override
  State<_Editor<T>> createState() => _EditorState<T>();
}

class _EditorState<T> extends State<_Editor<T>> {
  final _keys = MutationKeys();
  late final _title = TextEditingController(text: widget.initialTitle);
  late final _body = TextEditingController(text: widget.initialBody);
  bool _saving = false;
  Object? _error;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (_saving || body.isEmpty || (widget.withTitle && title.isEmpty)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.save(
        title,
        body,
        Options(headers: {'Idempotency-Key': _keys.of('$title\u0000$body')}),
      );
      if (mounted) Navigator.pop(context, result);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(widget.label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.withTitle)
              TextField(
                controller: _title,
                enabled: !_saving,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: l.forumTopicTitle),
              ),
            TextField(
              controller: _body,
              enabled: !_saving,
              minLines: 2,
              maxLines: 6,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: widget.bodyLabel ?? l.forumText,
              ),
            ),
            if (_error case final Object error)
              Text(
                apiFailureMessage(l, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(l.communityCancel),
        ),
        FilledButton(
          onPressed:
              _saving ||
                  _body.text.trim().isEmpty ||
                  (widget.withTitle && _title.text.trim().isEmpty)
              ? null
              : _submit,
          child: Text(l.communitySave),
        ),
      ],
    );
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/api/mutation_keys.dart';
import '../../core/l10n/l10n.dart';

String _localDeadline(BuildContext context, DateTime deadline) {
  final local = deadline.toLocal();
  final date = MaterialLocalizations.of(context).formatCompactDate(local);
  final time = TimeOfDay.fromDateTime(local).format(context);
  return '$date $time';
}

class PollEditorDialog extends ConsumerStatefulWidget {
  const PollEditorDialog({required this.page, this.initial, super.key});

  final CommunityPageOutput page;
  final PagePostOutput? initial;

  @override
  ConsumerState<PollEditorDialog> createState() => _PollEditorDialogState();
}

class _PollEditorDialogState extends ConsumerState<PollEditorDialog> {
  final _keys = MutationKeys();
  late final _question = TextEditingController(text: widget.initial?.body);
  PollResult? get _initial => switch (widget.initial?.poll) {
    final PollResult poll => poll,
    _ => null,
  };
  late final _labels = [
    if (_initial case final poll?)
      for (final option in poll.options)
        TextEditingController(text: option.label)
    else
      for (var i = 0; i < widget.page.pollMinOptions!; i++)
        TextEditingController(),
  ];
  late bool _anonymous = _initial?.anonymous ?? false;
  late bool _multiple = _initial?.multiple ?? false;
  late bool _allowChanges = _initial?.allowChanges ?? false;
  late DateTime? _deadline = _initial?.endsAt;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _question.dispose();
    for (final label in _labels) {
      label.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final existing = _deadline?.toLocal();
    final initial = existing != null && existing.isAfter(now) ? existing : now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now,
      lastDate: DateTime(initial.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    setState(() {
      _deadline = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _save(List<String> labels) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final initial = widget.initial;
    final body = PagePostInput(
      body: _question.text.trim(),
      photoIds: initial?.photos.map((photo) => photo.id).toList(),
      pinnedUntil: initial?.pinnedUntil,
      closed: initial?.closed ?? false,
      poll: PollInput(
        options: labels,
        anonymous: _anonymous,
        multiple: _multiple,
        allowChanges: _allowChanges,
        endsAt: _deadline,
      ),
    );
    final options = Options(
      headers: {'Idempotency-Key': _keys.of(jsonEncode(body))},
    );
    try {
      final api = ref.read(campusApiProvider).communityPages;
      if (initial == null) {
        await api.publishPagePost(
          pageId: widget.page.id,
          body: body,
          options: options,
        );
      } else {
        await api.editPagePost(
          pageId: widget.page.id,
          postId: initial.id,
          body: body,
          options: options,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = _labels.map((label) => label.text.trim()).toList();
    final deadline = _deadline;
    final validDeadline =
        deadline == null ||
        deadline == _initial?.endsAt ||
        deadline.isAfter(DateTime.now());
    final valid =
        _question.text.trim().isNotEmpty &&
        labels.every((label) => label.isNotEmpty) &&
        labels.map((label) => label.toLowerCase()).toSet().length ==
            labels.length &&
        validDeadline;
    return AlertDialog(
      title: Text(
        widget.initial == null ? l.communityNewPoll : l.communityEdit,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _question,
                autofocus: true,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: l.pollQuestion),
              ),
              for (final (index, controller) in _labels.indexed)
                TextField(
                  key: ObjectKey(controller),
                  controller: controller,
                  enabled: !_busy,
                  maxLength: widget.page.pollOptionMaxLength,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: l.pollOption(index + 1),
                    suffixIcon: _labels.length <= widget.page.pollMinOptions!
                        ? null
                        : IconButton(
                            tooltip: l.pollRemoveOption,
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _labels.removeAt(index).dispose();
                                  }),
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              TextButton(
                onPressed:
                    _busy || _labels.length >= widget.page.pollMaxOptions!
                    ? null
                    : () =>
                          setState(() => _labels.add(TextEditingController())),
                child: Text(l.pollAddOption),
              ),
              SwitchListTile(
                title: Text(l.pollAnonymous),
                value: _anonymous,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _anonymous = value),
              ),
              SwitchListTile(
                title: Text(l.pollMultiple),
                value: _multiple,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _multiple = value),
              ),
              SwitchListTile(
                title: Text(l.pollAllowChanges),
                value: _allowChanges,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _allowChanges = value),
              ),
              ListTile(
                title: Text(l.pollDeadline),
                subtitle: deadline == null
                    ? null
                    : Text(_localDeadline(context, deadline)),
                onTap: _busy ? null : _pickDeadline,
                trailing: deadline == null
                    ? null
                    : IconButton(
                        tooltip: l.pollClearDeadline,
                        onPressed: _busy
                            ? null
                            : () => setState(() => _deadline = null),
                        icon: const Icon(Icons.close),
                      ),
              ),
              if (!validDeadline) Text(l.pollFutureDeadline),
              if (_error case final error?) Text(apiFailureMessage(l, error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(l.communityCancel),
        ),
        FilledButton(
          onPressed: _busy || !valid ? null : () => _save(labels),
          child: Text(l.communitySave),
        ),
      ],
    );
  }
}

/// Toggle one option in the current draft while honoring the poll's mode.
Set<String> selectPollOption(
  Set<String> current,
  String id, {
  required bool multiple,
}) {
  if (current.contains(id)) return {...current}..remove(id);
  return multiple ? {...current, id} : {id};
}

class PagePollBallot extends ConsumerStatefulWidget {
  const PagePollBallot({
    required this.post,
    required this.poll,
    required this.onVote,
    super.key,
  });

  final PagePostOutput post;
  final PollResult poll;
  final VoidCallback onVote;

  @override
  ConsumerState<PagePollBallot> createState() => _PagePollBallotState();
}

class _PagePollBallotState extends ConsumerState<PagePollBallot> {
  final _keys = MutationKeys();
  Set<String>? _selection;
  bool _busy = false;
  Object? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _trackDeadline();
  }

  @override
  void didUpdateWidget(PagePollBallot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.poll.endsAt != oldWidget.poll.endsAt) _trackDeadline();
  }

  void _trackDeadline() {
    _timer?.cancel();
    final remaining = widget.poll.endsAt?.difference(DateTime.now());
    if (remaining != null && !remaining.isNegative) {
      _timer = Timer(remaining, () => setState(() {}));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _vote(Set<String> selection) async {
    final ids = selection.toList()..sort();
    final intent = jsonEncode(ids);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(campusApiProvider)
          .communityPages
          .voteOnPagePoll(
            pageId: widget.post.pageId,
            postId: widget.post.id,
            body: PollVoteInput(optionIds: ids),
            options: Options(headers: {'Idempotency-Key': _keys.of(intent)}),
          );
      _keys.done(intent);
      if (mounted) {
        _selection = null;
        widget.onVote();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final poll = widget.poll;
    final own = poll.myOptionIds.toSet();
    final selection = (_selection ?? own).intersection(
      poll.options.map((option) => option.id).toSet(),
    );
    final deadline = poll.endsAt;
    final expired =
        poll.expired || (deadline != null && !deadline.isAfter(DateTime.now()));
    final canVote = poll.canVote && !expired;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(poll.anonymous ? l.pollAnonymous : l.pollOpen),
        if (deadline != null)
          Text(l.pollEndsAt(_localDeadline(context, deadline))),
        if (expired) Text(l.pollEnded),
        if (canVote)
          Text(poll.multiple ? l.pollChooseMultiple : l.pollChooseSingle),
        for (final option in poll.options)
          Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(option.label),
                  subtitle: Text(
                    own.contains(option.id)
                        ? l.pollYourChoice(option.votes)
                        : l.pollOptionVotes(option.votes),
                  ),
                  value: selection.contains(option.id),
                  onChanged: !canVote || _busy
                      ? null
                      : (_) => setState(() {
                          _selection = selectPollOption(
                            selection,
                            option.id,
                            multiple: poll.multiple,
                          );
                        }),
                ),
              ),
              if (!poll.anonymous)
                IconButton(
                  tooltip: l.pollVoters(option.label),
                  icon: const Icon(Icons.people_outline),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        _VotersDialog(post: widget.post, option: option),
                  ),
                ),
            ],
          ),
        Text(l.pollTotalVotes(poll.totalVotes)),
        if (own.isNotEmpty) Text(l.pollYouVoted),
        if (canVote)
          FilledButton(
            onPressed:
                _busy ||
                    selection.isEmpty ||
                    (own.length == selection.length &&
                        own.containsAll(selection))
                ? null
                : () => _vote(selection),
            child: Text(own.isEmpty ? l.pollVote : l.pollChangeVote),
          ),
        if (_error case final error?) Text(apiFailureMessage(l, error)),
      ],
    );
  }
}

class _VotersDialog extends ConsumerStatefulWidget {
  const _VotersDialog({required this.post, required this.option});

  final PagePostOutput post;
  final PollOptionResult option;

  @override
  ConsumerState<_VotersDialog> createState() => _VotersDialogState();
}

class _VotersDialogState extends ConsumerState<_VotersDialog> {
  final _cursors = <String?>[null];
  late Future<PagePollVoter> _load = _fetch();

  Future<PagePollVoter> _fetch() => ref
      .read(campusApiProvider)
      .communityPages
      .listPagePollVoters(
        pageId: widget.post.pageId,
        postId: widget.post.id,
        optionId: widget.option.id,
        cursor: _cursors.last,
      );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FutureBuilder(
      future: _load,
      builder: (context, snapshot) {
        final page = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        return AlertDialog(
          title: Text(l.pollVoters(widget.option.label)),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: switch (page) {
                final data? =>
                  data.items.isEmpty
                      ? Text(l.pollNoVoters)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final voter in data.items)
                              ListTile(
                                title: Text(
                                  '${voter.firstName} ${voter.lastName}'.trim(),
                                ),
                              ),
                          ],
                        ),
                _ when snapshot.hasError => Text(
                  apiFailureMessage(l, snapshot.error!),
                ),
                _ => const LinearProgressIndicator(),
              },
            ),
          ),
          actions: [
            if (_cursors.length > 1)
              TextButton(
                onPressed: () => setState(() {
                  _cursors.removeLast();
                  _load = _fetch();
                }),
                child: Text(l.pollPreviousVoters),
              ),
            if (page?.nextPage case final next?)
              TextButton(
                onPressed: () => setState(() {
                  _cursors.add(next);
                  _load = _fetch();
                }),
                child: Text(l.pollNextVoters),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.pollCloseVoters),
            ),
          ],
        );
      },
    );
  }
}

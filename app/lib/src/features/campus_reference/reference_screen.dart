import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_failure_message.dart';
import '../../core/l10n/l10n.dart';
import '../forum/forum_screens.dart';

const campusReferencePath = '/campus-reference';

class CampusReferenceScreen extends ConsumerStatefulWidget {
  const CampusReferenceScreen({super.key});

  @override
  ConsumerState<CampusReferenceScreen> createState() =>
      _CampusReferenceScreenState();
}

class _CampusReferenceScreenState extends ConsumerState<CampusReferenceScreen> {
  final _question = TextEditingController();
  CancelToken? _request;
  ReferenceAnswer? _result;
  Object? _error;

  @override
  void dispose() {
    _request?.cancel();
    _question.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final question = _question.text.trim();
    if (question.isEmpty || _request != null) return;
    FocusScope.of(context).unfocus();
    final request = CancelToken();
    setState(() {
      _request = request;
      _result = null;
      _error = null;
    });
    try {
      final result = await ref
          .read(campusApiProvider)
          .campusReference
          .askCampusReference(
            body: ReferenceQuestion(question: question),
            cancelToken: request,
          );
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: Text(l.campusReferenceTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _question,
            enabled: _request == null,
            decoration: InputDecoration(labelText: l.campusReferenceQuestion),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _ask(),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: _request == null ? _ask : null,
              child: Text(l.campusReferenceAsk),
            ),
          ),
          const SizedBox(height: 20),
          if (_request != null) const LinearProgressIndicator(),
          if (_error case final Object error) Text(apiFailureMessage(l, error)),
          if (result != null) ...[
            if (result.answer case final answer?) SelectableText(answer),
            if (result.mode == ReferenceAnswerMode.search)
              Text(l.campusReferenceTextResults),
            if (result.mode == ReferenceAnswerMode.noAnswer)
              Text(l.campusReferenceNoAnswer),
            if (result.draft case final ReferenceDraft draft)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: () => openForumDraft(
                    context,
                    ref,
                    title: draft.title,
                    body: draft.body,
                  ),
                  child: Text(l.campusReferenceAskForum),
                ),
              ),
            for (final source in result.citations)
              Card(
                child: ListTile(
                  title: Text(source.title),
                  subtitle: Text('${_sourceLabel(l, source)}\n${source.text}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push(
                    source.topicId != null
                        ? forumTopicPath(source.topicId!)
                        : '$campusReferencePath/fragments/${Uri.encodeComponent(source.id)}',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

String _sourceLabel(AppLocalizations l, ReferenceCitation source) =>
    source.source == ReferenceSource.official
    ? l.campusReferenceOfficial
    : l.campusReferenceCommunity;

final _fragment = FutureProvider.autoDispose.family((ref, String id) {
  return ref
      .watch(campusApiProvider)
      .campusReference
      .readReferenceFragment(fragmentId: id);
});

class ReferenceFragmentScreen extends ConsumerWidget {
  const ReferenceFragmentScreen({required this.id, super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.campusReferenceOfficial)),
      body: ref
          .watch(_fragment(id))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Padding(
              padding: const EdgeInsets.all(16),
              child: Text(apiFailureMessage(l, error)),
            ),
            data: (source) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  source.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                if (source.version case final version?)
                  Text(l.campusReferenceVersion(version)),
                const SizedBox(height: 12),
                SelectableText(source.text),
              ],
            ),
          ),
    );
  }
}

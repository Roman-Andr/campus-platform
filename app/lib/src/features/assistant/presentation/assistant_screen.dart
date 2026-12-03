import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../listings/application/listings.dart';
import '../../listings/presentation/status_labels.dart';
import '../data/assistant_api.dart';
import 'assistant_consent.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _composer = TextEditingController();
  final _cancel = CancelToken();
  final _sendKeys = MutationKeys();
  final _clearKeys = MutationKeys();
  final _exchanges = <AssistantExchange>[];
  final _reply = StringBuffer();
  final _readCalls = <String>[];
  final _listingIds = <String>[];
  String? _cursor;
  String? _prompt;
  int? _limit;
  bool _busy = false;
  bool _consentRequired = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    _composer.dispose();
    super.dispose();
  }

  void _start() => setState(() {
    _busy = true;
    _error = null;
  });

  Future<void> _load({String? cursor}) async {
    if (_busy) return;
    _start();
    try {
      final page = await ref
          .read(assistantApiProvider)
          .history(_cancel, cursor: cursor);
      if (!mounted) return;
      setState(() {
        if (cursor == null) _exchanges.clear();
        _exchanges.addAll(page.items);
        _cursor = page.nextPage;
        _limit = page.messageMaxChars;
        _consentRequired = page.providerConsentRequired;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    if (_busy ||
        _limit == null ||
        _consentRequired ||
        text.isEmpty ||
        text.runes.length > _limit!) {
      return;
    }
    _start();
    setState(() => _prompt = text);
    _composer.clear();
    var clearedRemotely = false;
    try {
      final api = ref.read(assistantApiProvider);
      await for (final update in api.send(text, _sendKeys.of(text), _cancel)) {
        if (!mounted) return;
        setState(() {
          switch (update) {
            case AssistantDelta(:final text):
              _reply.write(text);
            case AssistantReadCall(:final name):
              _readCalls.add(name);
            case AssistantListing(:final id):
              _listingIds.add(id);
            case AssistantDone(:final exchange):
              _exchanges.removeWhere((existing) => existing.id == exchange.id);
              _exchanges.insert(0, exchange);
              _prompt = null;
              _sendKeys.done(text);
          }
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      _composer.text = text;
      final failure = ApiFailure.from(error);
      final code = failure is ProblemFailure ? failure.code : null;
      clearedRemotely = code == ProblemCode.assistantCleared;
      setState(() {
        _error = code == ProblemCode.aiConsentRequired ? null : error;
        if (code == ProblemCode.aiConsentRequired) _consentRequired = true;
      });
      if (clearedRemotely) {
        _sendKeys.done(text);
        _exchanges.clear();
        _cursor = null;
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _prompt = null;
          _reply.clear();
          _readCalls.clear();
          _listingIds.clear();
        });
      }
    }
  }

  Future<void> _reviewConsent() async {
    final accepted = await showCampusDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        child: SizedBox(
          width: CampusGeometry.readingWidth,
          height: MediaQuery.sizeOf(context).height * .7,
          child: AssistantConsent(
            onAccepted: () => Navigator.pop(context, true),
          ),
        ),
      ),
    );
    if (accepted == true && mounted) await _load();
  }

  Future<void> _clear() async {
    final l10n = context.l10n;
    final confirmed = await showCampusDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.assistantClear),
        content: Text(l10n.assistantClearPrompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.consentCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.assistantClear),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    _start();
    const intent = 'clear';
    try {
      await ref
          .read(assistantApiProvider)
          .clear(_clearKeys.of(intent), _cancel);
      if (!mounted) return;
      _clearKeys.done(intent);
      _sendKeys.done(_composer.text.trim());
      setState(() {
        _exchanges.clear();
        _cursor = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    final canCompose = _limit != null && !_busy && !_consentRequired;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.assistantTitle),
        actions: [
          IconButton(
            onPressed: _busy || _limit == null ? null : _clear,
            icon: const Icon(Icons.delete_outline),
            tooltip: l10n.assistantClear,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_consentRequired)
              InlineNotice(
                message: l10n.assistantConsentRequired,
                action: TextButton(
                  onPressed: _reviewConsent,
                  child: Text(l10n.assistantReviewConsent),
                ),
              ),
            if (_busy)
              LinearProgressIndicator(
                semanticsLabel: _prompt == null
                    ? null
                    : l10n.assistantResponding,
              ),
            if (error != null)
              InlineNotice(
                message: _failureMessage(l10n, error),
                tone: NoticeTone.error,
                action: _limit == null
                    ? TextButton(onPressed: _load, child: Text(l10n.errorRetry))
                    : null,
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  reverse: true,
                  padding: CampusSpace.page,
                  children: [
                    if (_prompt case final prompt?)
                      _ExchangeView(
                        prompt: prompt,
                        answer: _reply.toString(),
                        readCalls: _readCalls,
                        listingIds: _listingIds,
                      ),
                    for (final exchange in _exchanges)
                      _ExchangeView(
                        prompt: exchange.prompt,
                        answer: exchange.answer,
                        readCalls: exchange.readCalls,
                        listingIds: exchange.listingIds,
                      ),
                    if (_cursor case final cursor?)
                      TextButton(
                        onPressed: _busy ? null : () => _load(cursor: cursor),
                        child: Text(l10n.assistantEarlier),
                      ),
                    if (_exchanges.isEmpty && _prompt == null && _limit != null)
                      Text(l10n.assistantEmpty),
                  ],
                ),
              ),
            ),
            if (!_consentRequired)
              Padding(
                padding: CampusSpace.page,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _composer,
                        enabled: canCompose,
                        maxLength: _limit,
                        minLines: 1,
                        maxLines: 4,
                        decoration: InputDecoration(
                          labelText: l10n.assistantPrompt,
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _composer,
                      builder: (context, value, _) => IconButton.filled(
                        onPressed: canCompose && value.text.trim().isNotEmpty
                            ? _send
                            : null,
                        tooltip: l10n.assistantSend,
                        icon: const Icon(Icons.send),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _failureMessage(
  AppLocalizations l10n,
  Object error,
) => switch (ApiFailure.from(error)) {
  ProblemFailure(code: ProblemCode.aiUnavailable) => l10n.assistantUnavailable,
  ProblemFailure(code: ProblemCode.aiQuotaExceeded) => l10n.assistantQuota,
  ProblemFailure(code: ProblemCode.assistantBusy) => l10n.assistantBusy,
  ProblemFailure(code: ProblemCode.assistantCleared) => l10n.assistantCleared,
  _ => apiFailureMessage(l10n, error),
};

class _ExchangeView extends StatelessWidget {
  const _ExchangeView({
    required this.prompt,
    required this.answer,
    required this.readCalls,
    required this.listingIds,
  });

  final String prompt;
  final String answer;
  final List<String> readCalls;
  final List<String> listingIds;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = Theme.of(context).textTheme.labelLarge;
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.assistantYou, style: label, textAlign: TextAlign.end),
          SelectableText(prompt, textAlign: TextAlign.end),
          if (answer.isNotEmpty ||
              readCalls.isNotEmpty ||
              listingIds.isNotEmpty) ...[
            const SizedBox(height: CampusSpace.md),
            Text(l10n.assistantTitle, style: label),
            for (final name in readCalls) Text(l10n.assistantReadCall(name)),
            if (answer.isNotEmpty) SelectableText(answer),
            for (final id in listingIds) _AssistantListingCard(id: id),
          ],
        ],
      ),
    );
  }
}

class _AssistantListingCard extends ConsumerWidget {
  const _AssistantListingCard({required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listing = ref.watch(listingProvider(id)).value;
    if (listing == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Card(
      child: ListTile(
        title: Text(listing.title),
        subtitle: Text(listingKindName(l10n, listing.kind)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/listings/${Uri.encodeComponent(id)}'),
      ),
    );
  }
}

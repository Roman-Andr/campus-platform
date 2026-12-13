import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/network_status.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/router/app_router.dart';
import '../data/assistant_api.dart';
import '../data/assistant_temporary_api.dart';
import 'assistant_consent.dart';

class TemporaryAssistantScreen extends ConsumerStatefulWidget {
  const TemporaryAssistantScreen({required this.observer, super.key});

  final RouteObserver<ModalRoute<dynamic>> observer;

  @override
  ConsumerState<TemporaryAssistantScreen> createState() =>
      _TemporaryAssistantState();
}

class _TemporaryAssistantState extends ConsumerState<TemporaryAssistantScreen>
    with WidgetsBindingObserver, RouteAware {
  static const _transcriptLimit = 12;
  static const _contextLimit = 6;

  final _composer = TextEditingController();
  final _turns = <AssistantExchange>[];
  final _reply = StringBuffer();
  CancelToken _cancel = CancelToken();
  ModalRoute<dynamic>? _route;
  AssistantTemporaryOptions? _options;
  String? _prompt;
  Object? _error;
  int _generation = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of<dynamic>(context);
    if (_route == route) return;
    widget.observer.unsubscribe(this);
    _route = route;
    if (route != null) widget.observer.subscribe(this, route);
  }

  @override
  void didPushNext() {
    scheduleMicrotask(() {
      if (!mounted) return;
      _forget();
      if (_route?.isCurrent == true) unawaited(_load());
    });
  }

  @override
  void didPopNext() {
    scheduleMicrotask(() {
      if (mounted && _options == null) unawaited(_load());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _forget();
    } else if (state == AppLifecycleState.resumed && _options == null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.observer.unsubscribe(this);
    _generation++;
    _cancel.cancel();
    _turns.clear();
    _reply.clear();
    _prompt = null;
    _error = null;
    _composer.clear();
    _composer.dispose();
    super.dispose();
  }

  void _forget() {
    _generation++;
    _cancel.cancel();
    _cancel = CancelToken();
    _composer.clear();
    setState(() {
      _turns.clear();
      _reply.clear();
      _prompt = null;
      _error = null;
      _options = null;
      _busy = false;
    });
  }

  Future<void> _load() async {
    if (_busy) return;
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final options = await ref
          .read(temporaryAssistantApiProvider)
          .options(_cancel);
      if (mounted && generation == _generation) {
        setState(() => _options = options);
      }
    } on Object catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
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
    if (mounted && accepted == true) await _load();
  }

  Future<void> _send() async {
    final options = _options;
    final text = _composer.text.trim();
    if (_busy ||
        options == null ||
        options.providerConsentRequired ||
        !ref.read(networkStatusProvider) ||
        text.isEmpty ||
        text.runes.length > options.messageMaxChars) {
      return;
    }
    final generation = _generation;
    final history = _turns
        .take(_contextLimit)
        .map(
          (turn) => AssistantTemporaryContext(
            prompt: String.fromCharCodes(turn.prompt.runes.take(8192)),
            answer: String.fromCharCodes(turn.answer.runes.take(16384)),
          ),
        )
        .toList(growable: false);
    _composer.clear();
    setState(() {
      _busy = true;
      _error = null;
      _prompt = text;
    });
    try {
      final changes = ref
          .read(temporaryAssistantApiProvider)
          .send(text, const Uuid().v7(), history, _cancel);
      await for (final change in changes) {
        if (!mounted || generation != _generation) return;
        setState(() {
          switch (change) {
            case AssistantDelta(:final text):
              _reply.write(text);
            case AssistantDone(:final exchange):
              _turns.insert(0, exchange);
              if (_turns.length > _transcriptLimit) _turns.removeLast();
              _prompt = null;
              _reply.clear();
            case AssistantReadCall():
            case AssistantListing():
              break; // Temporary text never renders Campus cards.
          }
        });
      }
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      _composer.text = text;
      setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _prompt = null;
          _reply.clear();
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final online = ref.watch(networkStatusProvider);
    final options = _options;
    final canCompose =
        online && !_busy && options != null && !options.providerConsentRequired;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.assistantTemporaryTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: l10n.assistantTemporaryEnd,
            onPressed: () {
              _forget();
              if (context.canPop()) {
                context.pop();
              } else {
                // The normal app entry opens temporary chat on top of the
                // saved assistant. Standalone deep links still have an exit.
                context.go(AppRoutes.assistant);
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: CampusSpace.page,
          child: Column(
            spacing: CampusSpace.sm,
            children: [
              InlineNotice(message: l10n.assistantTemporaryNotice),
              if (_options?.providerConsentRequired == true)
                InlineNotice(
                  message: l10n.assistantConsentRequired,
                  action: TextButton(
                    onPressed: online && !_busy ? _reviewConsent : null,
                    child: Text(l10n.assistantReviewConsent),
                  ),
                ),
              if (_error case final error?)
                InlineNotice(
                  message: options == null
                      ? apiFailureMessage(l10n, error)
                      : '${apiFailureMessage(l10n, error)} ${l10n.assistantTemporaryRetryWarning}',
                  tone: NoticeTone.error,
                  action: options == null
                      ? TextButton(
                          onPressed: online && !_busy ? _load : null,
                          child: Text(l10n.errorRetry),
                        )
                      : null,
                ),
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: ListView(
                  reverse: true,
                  children: [
                    if (_prompt case final pending?)
                      _TemporaryTurn(
                        prompt: pending,
                        answer: _reply.toString(),
                      ),
                    for (final turn in _turns)
                      _TemporaryTurn(prompt: turn.prompt, answer: turn.answer),
                  ],
                ),
              ),
              Row(
                spacing: CampusSpace.sm,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _composer,
                      enabled: canCompose,
                      maxLength: options?.messageMaxChars,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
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
            ],
          ),
        ),
      ),
    );
  }
}

class _TemporaryTurn extends StatelessWidget {
  const _TemporaryTurn({required this.prompt, required this.answer});

  final String prompt;
  final String answer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CampusSpace.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CampusSpace.xs,
      children: [
        SelectableText(prompt, textAlign: TextAlign.end),
        if (answer.isNotEmpty) SelectableText(answer),
      ],
    ),
  );
}

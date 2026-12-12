import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/mutation_keys.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_upload.dart';
import '../../../core/router/app_router.dart';
import '../../booking/application/booking.dart';
import '../../listings/application/listings.dart';
import '../../listings/presentation/status_labels.dart';
import '../application/assistant_share.dart';
import '../data/assistant_api.dart';
import '../data/assistant_photos.dart';
import 'assistant_action_view.dart';
import 'assistant_answer_export.dart';
import 'assistant_consent.dart';
import 'assistant_conversations.dart';
import 'assistant_dictation.dart';
import 'assistant_markdown.dart';
import 'assistant_photo_draft_thumbnail.dart';
import 'assistant_photo_view.dart';
import 'assistant_read_aloud.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({this.conversationId, super.key});

  final String? conversationId;

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _composer = TextEditingController();
  Object? _acceptedShareOwner;
  ProviderSubscription<AsyncValue<AuthenticationStatus>>? _shareSession;
  var _cancel = CancelToken();
  final _speech = AssistantSpeechController();
  final _sendKeys = MutationKeys();
  final _clearKeys = MutationKeys();
  final _actionKeys = MutationKeys();
  final _resolvedActions = <String, AssistantActionCard>{};
  final _actionErrors = <String, String>{};
  final _exchanges = <AssistantExchange>[];
  final _reply = StringBuffer();
  final _readCalls = <String>[];
  final _photos = <AssistantPhotoDraft>[];
  int _photoLimit = 0;
  bool _pickingPhotos = false;
  bool _uploadingPhotos = false;
  String? _photoError;
  final _listingIds = <String>[];
  String? _cursor;
  String? _activeConversation;
  String? _conversationTitle;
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _speech.stop();
  }

  @override
  void dispose() {
    _cancel.cancel();
    _shareSession?.close();
    _speech.dispose();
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
          .history(
            _cancel,
            cursor: cursor,
            conversationId: widget.conversationId,
          );
      if (!mounted) return;
      setState(() {
        if (cursor == null) {
          _exchanges.clear();
          _resolvedActions.clear();
          _actionErrors.clear();
        }
        _exchanges.addAll(page.items);
        _cursor = page.nextPage;
        _limit = page.messageMaxChars;
        _activeConversation = page.conversationId;
        _conversationTitle = page.conversationTitle;
        _photoLimit = page.photoLimit;
        _consentRequired = page.providerConsentRequired;
      });
      _speech.retainVisibleAnswers(_exchanges.map((exchange) => exchange.id));
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPhotos() async {
    final remaining = _photoLimit - _photos.length;
    if (remaining <= 0 || _pickingPhotos) return;
    setState(() {
      _pickingPhotos = true;
      _photoError = null;
    });
    try {
      final max = ref.read(photoConfigProvider).maxBytes;
      final selections = await ref
          .read(photoPickerProvider)
          .gallery(limit: remaining);
      final photos = <AssistantPhotoDraft>[];
      for (final photo in selections.take(remaining)) {
        if (await photo.length() > max) {
          if (mounted) {
            setState(
              () => _photoError = context.l10n.photoTooLarge(
                photo.name,
                (max / 1048576).floor(),
              ),
            );
          }
          continue;
        }
        photos.add(AssistantPhotoDraft(photo.name, await photo.readAsBytes()));
      }
      if (mounted) setState(() => _photos.addAll(photos));
    } on Object {
      if (mounted) {
        setState(() => _photoError = context.l10n.assistantPhotoFailed);
      }
    } finally {
      if (mounted) setState(() => _pickingPhotos = false);
    }
  }

  Future<void> _send({bool includePhotos = true}) async {
    if (_acceptedShareOwner != null &&
        _clearForeignShare(ref.read(authStatusProvider).asData?.value)) {
      return;
    }
    final sharedOwner = _acceptedShareOwner;
    final requestCancel = _cancel;
    final text = _composer.text.trim();
    final photos = includePhotos
        ? List.of(_photos)
        : const <AssistantPhotoDraft>[];
    if (!ref.read(networkStatusProvider) ||
        _busy ||
        _pickingPhotos ||
        _limit == null ||
        _consentRequired ||
        (text.isEmpty && photos.isEmpty) ||
        text.runes.length > _limit!) {
      return;
    }
    _start();
    setState(() => _prompt = text);
    _composer.clear();
    var clearedRemotely = false;
    var intent = text;
    try {
      final ids = <String>[];
      if (photos.isNotEmpty) {
        setState(() {
          _uploadingPhotos = true;
          _photoError = null;
        });
        final uploader = ref.read(assistantPhotosProvider);
        for (final photo in photos) {
          ids.add(await uploader.upload(photo, requestCancel));
          if (!mounted || !_ownsShareSession(sharedOwner)) return;
        }
        setState(() => _uploadingPhotos = false);
        intent = jsonEncode([text, ids]);
      }
      final api = ref.read(assistantApiProvider);
      await for (final update in api.send(
        text,
        _sendKeys.of(intent),
        requestCancel,
        photoIds: ids,
        conversationId: widget.conversationId,
      )) {
        if (!mounted || !_ownsShareSession(sharedOwner)) return;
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
              _sendKeys.done(intent);
              _photos.removeWhere(photos.contains);
          }
        });
      }
    } on Object catch (error) {
      if (!mounted || !_ownsShareSession(sharedOwner)) return;
      _composer.text = text;
      final failure = ApiFailure.from(error);
      final code = failure is ProblemFailure ? failure.code : null;
      clearedRemotely = code == ProblemCode.assistantCleared;
      setState(() {
        if (_uploadingPhotos) {
          _photoError = context.l10n.assistantPhotoFailed;
        } else {
          _error = code == ProblemCode.aiConsentRequired ? null : error;
        }
        if (code == ProblemCode.aiConsentRequired) _consentRequired = true;
      });
      if (clearedRemotely) {
        _sendKeys.done(intent);
        for (final photo in photos) {
          photo.reset();
        }
        _exchanges.clear();
        _speech.stop();
        _cursor = null;
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploadingPhotos = false;
          _prompt = null;
          _reply.clear();
          _readCalls.clear();
          _listingIds.clear();
        });
      }
    }
  }

  Future<bool> _resolve(
    AssistantActionCard card,
    AssistantDecision decision,
  ) async {
    if (_busy || !ref.read(networkStatusProvider)) return false;
    _start();
    final key = '${card.id}/${decision.name}';
    try {
      final result = await ref
          .read(assistantApiProvider)
          .resolve(
            card,
            decision,
            _actionKeys.of(key),
            _cancel,
            conversationId: _activeConversation ?? widget.conversationId,
          );
      if (!mounted) return false;
      _actionKeys.done(key);
      setState(() {
        _actionErrors.remove(card.id);
        _resolvedActions[card.id] = result;
      });
      if (result.state == ActionState.executed) {
        switch (card.operation) {
          case 'book_resource_slot':
          case 'cancel_resource_booking':
            ref.invalidate(myResourceBookingsProvider);
            ref.invalidate(resourceSlotsProvider);
          case 'draft_message':
            break;
          default:
            ref.invalidate(listingProvider(card.targetId));
        }
      }
      return true;
    } on Object catch (error) {
      if (!mounted) return false;
      final failure = ApiFailure.from(error);
      final message = failure is ProblemFailure
          ? failure.problem.detail ?? failure.problem.title
          : _failureMessage(context.l10n, error);
      setState(() => _actionErrors[card.id] = message);
      if (failure is ProblemFailure) {
        setState(() => _busy = false);
        await _load();
        if (mounted) setState(() => _actionErrors[card.id] = message);
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editAction(AssistantActionCard card) async {
    if (!await _resolve(card, AssistantDecision.reject) || !mounted) return;
    final l10n = context.l10n;
    final target = '${card.targetLabel} (${card.targetId})';
    _composer.text = l10n.assistantActionChange(card.label, target);
    _composer.selection = TextSelection.collapsed(
      offset: _composer.text.length,
    );
  }

  void _selectOption(AssistantOption option) {
    _composer.text = context.l10n.assistantActionChoice(
      '${option.title} (${option.listingId})',
    );
    unawaited(_send(includePhotos: false));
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
    if (confirmed != true ||
        !mounted ||
        _busy ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _start();
    const intent = 'clear';
    try {
      await ref
          .read(assistantApiProvider)
          .clear(
            _clearKeys.of(intent),
            _cancel,
            conversationId: widget.conversationId,
          );
      if (!mounted) return;
      _clearKeys.done(intent);
      _sendKeys.done(_composer.text.trim());
      _speech.stop();
      setState(() {
        _exchanges.clear();
        _photos.clear();
        _photoError = null;
        _cursor = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _emptyConversation(
    AppLocalizations l10n,
    bool canCompose,
    int maxChars,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(l10n.assistantEmpty),
      if (canCompose) ...[
        const SizedBox(height: CampusSpace.sm),
        ValueListenableBuilder(
          valueListenable: _composer,
          builder: (context, value, _) => Wrap(
            spacing: CampusSpace.sm,
            runSpacing: CampusSpace.xs,
            children: [
              for (final (label, prompt) in [
                (l10n.assistantStarterEvents, l10n.assistantStarterEvents),
                (l10n.assistantStarterBookings, l10n.assistantStarterBookings),
                (l10n.assistantStarterRoom, l10n.assistantStarterRoom),
                (l10n.assistantReferenceStarter, l10n.assistantReferencePrompt),
              ])
                ActionChip(
                  label: Text(label),
                  onPressed:
                      value.text.isEmpty && prompt.runes.length <= maxChars
                      ? () {
                          if (_composer.text.isNotEmpty) return;
                          _composer.value = TextEditingValue(
                            text: prompt,
                            selection: TextSelection.collapsed(
                              offset: prompt.length,
                            ),
                          );
                        }
                      : null,
                ),
            ],
          ),
        ),
      ],
    ],
  );

  Object? _shareOwner(AuthenticationStatus? status) =>
      status == AuthenticationStatus.authenticated
      ? ref.read(authStorageProvider).current?.sessionIdentity
      : null;

  void _reviewSharedDraft(AssistantSharedDraft shared, {required bool add}) {
    final owner = _shareOwner(ref.read(authStatusProvider).asData?.value);
    if (owner == null || !identical(owner, shared.owner)) return;
    String? combined;
    final image = shared.image;
    if (add) {
      final limit = _limit;
      if (ModalRoute.isCurrentOf(context) != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          !ref.read(networkStatusProvider) ||
          _busy ||
          _pickingPhotos ||
          _consentRequired ||
          limit == null) {
        return;
      }
      if (image != null) {
        if (!_sharedPhotoFits(shared)) return;
      } else {
        combined = appendAssistantSharedText(
          _composer.text,
          shared.text,
          limit,
        );
        if (combined == null) return;
      }
    }
    final inbox = ref.read(assistantSharedDraftProvider.notifier);
    if (!inbox.dismiss(shared, owner) || !add) return;
    _acceptedShareOwner = owner;
    _shareSession ??= ref.listenManual(authStatusProvider, (_, next) {
      _clearForeignShare(next.asData?.value);
    });
    if (image != null) {
      final name = context.l10n.assistantSharePhotoName;
      setState(() {
        _photoError = null;
        _photos.add(AssistantPhotoDraft(name, image.bytes));
      });
    } else if (combined != null) {
      _composer.value = TextEditingValue(
        text: combined,
        selection: TextSelection.collapsed(offset: combined.length),
      );
    }
  }

  bool _sharedPhotoFits(AssistantSharedDraft shared) =>
      _photos.length < _photoLimit &&
      (shared.image?.bytes.length ?? 0) <=
          ref.read(photoConfigProvider).maxBytes;

  bool _ownsShareSession(Object? owner) =>
      owner == null ||
      identical(owner, _shareOwner(ref.read(authStatusProvider).asData?.value));

  bool _clearForeignShare(AuthenticationStatus? status) {
    final owner = _acceptedShareOwner;
    if (owner == null || identical(owner, _shareOwner(status))) return false;
    _acceptedShareOwner = null;
    _cancel.cancel();
    _cancel = CancelToken();
    _composer.clear();
    if (mounted) {
      setState(() {
        _prompt = null;
        _reply.clear();
        _readCalls.clear();
        _listingIds.clear();
        _exchanges.clear();
        _photos.clear();
        _speech.stop();
      });
    }
    return true;
  }

  Widget _sharedPhotoReview(AssistantSharedDraft shared, bool canCompose) {
    final l10n = context.l10n;
    final fits = _sharedPhotoFits(shared);
    return Padding(
      padding: CampusSpace.page,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(CampusSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CampusSpace.xs,
            children: [
              Text(l10n.assistantSharePhotoReview),
              SizedBox.square(
                dimension: 80,
                child: AssistantPhotoDraftThumbnail(
                  bytes: shared.image!.bytes,
                  fit: BoxFit.contain,
                  label: l10n.assistantSharePhotoName,
                ),
              ),
              if (_limit != null && !fits) Text(l10n.assistantShareNoPhotoSlot),
              Wrap(
                spacing: CampusSpace.xs,
                children: [
                  FilledButton(
                    onPressed: canCompose && fits
                        ? () => _reviewSharedDraft(shared, add: true)
                        : null,
                    child: Text(l10n.assistantShareAdd),
                  ),
                  TextButton(
                    onPressed: () => _reviewSharedDraft(shared, add: false),
                    child: Text(l10n.assistantShareKeep),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sharedTextReview(AssistantSharedDraft shared, bool canCompose) {
    final l10n = context.l10n;
    return Padding(
      padding: CampusSpace.page,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _composer,
        builder: (context, value, _) {
          final limit = _limit;
          final fits =
              limit != null &&
              appendAssistantSharedText(value.text, shared.text, limit) != null;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CampusSpace.xs,
                children: [
                  Text(l10n.assistantShareReview),
                  // This remains literal text, including any URL or markup.
                  Text(
                    shared.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (limit != null && !fits) Text(l10n.assistantShareTooLong),
                  Wrap(
                    spacing: CampusSpace.xs,
                    children: [
                      FilledButton(
                        onPressed: canCompose && fits
                            ? () => _reviewSharedDraft(shared, add: true)
                            : null,
                        child: Text(l10n.assistantShareAdd),
                      ),
                      TextButton(
                        onPressed: () => _reviewSharedDraft(shared, add: false),
                        child: Text(l10n.assistantShareKeep),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _chooseConversation() async {
    final selection = await showCampusDialog<AssistantConversationChoice>(
      context: context,
      builder: (_) => AssistantConversations(currentId: _activeConversation),
    );
    if (!mounted) return;
    if (selection == null || selection.id == widget.conversationId) {
      await _load();
      return;
    }
    if (!selection.deleted &&
        (_composer.text.trim().isNotEmpty || _photos.isNotEmpty)) {
      final confirmed = await showCampusDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.assistantConversationDiscardTitle),
          content: Text(context.l10n.assistantConversationDiscardPrompt),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.consentCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.assistantConversationDiscard),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    context.replace(AppRoutes.assistantFor(selection.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    final online = ref.watch(networkStatusProvider);
    final shared = ref.watch(assistantSharedDraftProvider);
    final shareOwner = shared == null
        ? null
        : _shareOwner(ref.watch(authStatusProvider).asData?.value);
    final canCompose =
        online &&
        _limit != null &&
        !_busy &&
        !_pickingPhotos &&
        !_consentRequired;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _conversationTitle ?? l10n.assistantTitle,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            onPressed: !online || _busy || _pickingPhotos
                ? null
                : _chooseConversation,
            icon: const Icon(Icons.forum_outlined),
            tooltip: l10n.assistantConversations,
          ),
          IconButton(
            onPressed: !online || _busy || _pickingPhotos || _limit == null
                ? null
                : _clear,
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
                  onPressed: online ? _reviewConsent : null,
                  child: Text(l10n.assistantReviewConsent),
                ),
              ),
            if (_busy)
              LinearProgressIndicator(
                semanticsLabel: _uploadingPhotos
                    ? l10n.assistantPhotoUploading
                    : (_prompt == null ? null : l10n.assistantResponding),
              ),
            if (error != null)
              InlineNotice(
                message: _failureMessage(l10n, error),
                tone: NoticeTone.error,
                action: online && _limit == null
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
                        photoIds: exchange.photoIds ?? const [],
                        answer: exchange.answer,
                        exportable: true,
                        speech: exchange.answer.trim().isEmpty
                            ? null
                            : AssistantReadAloud(
                                controller: _speech,
                                answerId: exchange.id,
                                answer: exchange.answer,
                              ),
                        readCalls: exchange.readCalls,
                        listingIds: exchange.listingIds,
                        details: [
                          for (final note
                              in exchange.actionNotices ??
                                  const <ActionNotice>[])
                            AssistantNoticeView(
                              notice: note,
                              onChoice: canCompose ? _selectOption : null,
                            ),
                          for (final card
                              in exchange.actions ??
                                  const <AssistantActionCard>[])
                            AssistantActionView(
                              key: ValueKey(card.id),
                              card: _resolvedActions[card.id] ?? card,
                              error: _actionErrors[card.id],
                              onConfirm: _busy || !online
                                  ? null
                                  : () => _resolve(
                                      card,
                                      card.operation == 'draft_message'
                                          ? AssistantDecision.sendDraft
                                          : AssistantDecision.confirm,
                                    ),
                              onReject: _busy || !online
                                  ? null
                                  : () => _resolve(
                                      card,
                                      AssistantDecision.reject,
                                    ),
                              onEdit: canCompose
                                  ? () => _editAction(card)
                                  : null,
                            ),
                        ],
                      ),
                    if (_cursor case final cursor?)
                      TextButton(
                        onPressed: _busy || !online
                            ? null
                            : () => _load(cursor: cursor),
                        child: Text(l10n.assistantEarlier),
                      ),
                    if (_exchanges.isEmpty && _prompt == null)
                      if (_limit case final limit?)
                        _emptyConversation(l10n, canCompose, limit),
                  ],
                ),
              ),
            ),
            if (shared != null && identical(shareOwner, shared.owner))
              if (shared.image == null)
                _sharedTextReview(shared, canCompose)
              else
                _sharedPhotoReview(shared, canCompose),
            if (_photoError case final message?)
              InlineNotice(message: message, tone: NoticeTone.error),
            if (_photos.isNotEmpty)
              Wrap(
                spacing: CampusSpace.sm,
                children: [
                  for (final photo in _photos)
                    InputChip(
                      avatar: AssistantPhotoDraftThumbnail(
                        bytes: photo.bytes,
                        fit: BoxFit.cover,
                      ),
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          photo.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      onDeleted: !_busy && !_pickingPhotos
                          ? () => setState(() {
                              _photos.remove(photo);
                              _photoError = null;
                            })
                          : null,
                      deleteButtonTooltipMessage: l10n.photoRemove,
                    ),
                ],
              ),
            if (!_consentRequired)
              Padding(
                padding: CampusSpace.page,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_photoLimit > 0)
                      IconButton(
                        onPressed: canCompose && _photos.length < _photoLimit
                            ? _pickPhotos
                            : null,
                        tooltip: l10n.assistantPhotoAttach,
                        icon: const Icon(Icons.attach_file),
                      ),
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
                    AssistantDictation(
                      controller: _composer,
                      enabled: canCompose,
                      maxChars: _limit,
                    ),
                    ValueListenableBuilder(
                      valueListenable: _composer,
                      builder: (context, value, _) => IconButton.filled(
                        onPressed:
                            canCompose &&
                                (value.text.trim().isNotEmpty ||
                                    _photos.isNotEmpty)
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
    this.photoIds = const [],
    required this.answer,
    required this.readCalls,
    required this.listingIds,
    this.speech,
    this.exportable = false,
    this.details = const [],
  });

  final String prompt;
  final List<String> photoIds;
  final String answer;
  final List<String> readCalls;
  final List<String> listingIds;
  final Widget? speech;
  final bool exportable;
  final List<Widget> details;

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
          if (prompt.isNotEmpty)
            SelectableText(prompt, textAlign: TextAlign.end),
          if (photoIds.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                spacing: CampusSpace.sm,
                runSpacing: CampusSpace.sm,
                children: [
                  for (final id in photoIds)
                    AssistantPhotoView(id: id, key: ValueKey(id)),
                ],
              ),
            ),
          if (answer.isNotEmpty ||
              readCalls.isNotEmpty ||
              listingIds.isNotEmpty ||
              details.isNotEmpty) ...[
            const SizedBox(height: CampusSpace.md),
            Text(l10n.assistantTitle, style: label),
            for (final name in readCalls) Text(l10n.assistantReadCall(name)),
            if (answer.isNotEmpty) ...[
              AssistantMarkdown(answer),
              if (speech != null || (exportable && answer.trim().isNotEmpty))
                Wrap(
                  spacing: CampusSpace.sm,
                  children: [
                    ?speech,
                    if (exportable && answer.trim().isNotEmpty)
                      AssistantAnswerExport(answer: answer),
                  ],
                ),
            ],
            for (final id in listingIds) _AssistantListingCard(id: id),
            ...details,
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

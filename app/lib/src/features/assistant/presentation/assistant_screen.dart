import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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
import '../../../core/photos/photo_image.dart';
import '../../../core/photos/photo_upload.dart';
import '../../../core/router/app_router.dart';
import '../../booking/application/booking.dart';
import '../../listings/application/assistant_listing_seed.dart';
import '../../listings/application/listings.dart';
import '../../listings/presentation/status_labels.dart';
import '../application/assistant_share.dart';
import '../data/assistant_api.dart';
import '../data/assistant_generation.dart';
import '../data/assistant_photo_raster.dart';
import '../data/assistant_photos.dart';
import '../data/assistant_pins_api.dart';
import 'assistant_action_view.dart';
import 'assistant_answer_export.dart';
import 'assistant_attachments.dart';
import 'assistant_bookmarks.dart';
import 'assistant_consent.dart';
import 'assistant_context.dart';
import 'assistant_conversations.dart';
import 'assistant_dictation.dart';
import 'assistant_markdown.dart';
import 'assistant_photo_draft_thumbnail.dart';
import 'assistant_photo_editor.dart';
import 'assistant_photo_view.dart';
import 'assistant_read_aloud.dart';

typedef AssistantHistoryOrigin = ({String turnId, AssistantMessagePart part});

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({
    this.conversationId,
    this.initialContext,
    this.initialOrigin,
    super.key,
  });

  final String? conversationId;
  final AssistantHistoryOrigin? initialOrigin;

  final AssistantContextTarget? initialContext;

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _composer = TextEditingController();
  Object? _acceptedShareOwner;
  ProviderSubscription<AsyncValue<AuthenticationStatus>>? _shareSession;
  var _cancel = CancelToken();
  final _speech = AssistantSpeechController();
  final _historyScroll = ScrollController();
  final _pinnedOrigin = GlobalKey();
  final _pinKeys = MutationKeys();
  var _sendKeys = MutationKeys();
  final _clearKeys = MutationKeys();
  final _actionKeys = MutationKeys();
  final _resolvedActions = <String, AssistantActionCard>{};
  final _actionErrors = <String, String>{};
  final _exchanges = <AssistantExchange>[];
  final _reply = StringBuffer();
  final _readCalls = <String>[];
  final _photos = <AssistantPhotoDraft>[];
  final _reusedPhotos = <AssistantRetainedPhoto>[];
  var _attachmentSession = CancelToken();
  Object? _attachmentHistoryOwner;
  int get _draftPhotoCount => _photos.length + _reusedPhotos.length;
  int _photoLimit = 0;
  bool _pickingPhotos = false;
  bool _editingPhoto = false;
  bool _uploadingPhotos = false;
  String? _photoError;
  final _listingIds = <String>[];
  AssistantContextTarget? _selectedContext;
  String? _cursor;
  AssistantPins? _pins;
  AssistantHistoryOrigin? _anchor;
  String? _activeConversation;
  String? _conversationTitle;
  String? _prompt;
  AssistantGeneration? _generation;
  CancelToken? _uploadCancel;
  ({String prompt, String answer, bool canEdit})? _interrupted;
  bool _generationAllowsEdit = false;
  int? _limit;
  bool _busy = false;
  bool _savedOriginUnavailable = false;
  bool _consentRequired = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _selectedContext = widget.initialContext;
    unawaited(_load(anchor: widget.initialOrigin));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) {
      _speech.stop();
      _uploadCancel?.cancel();
      if (_generation case final generation? when !generation.stopped) {
        generation.stop().ignore();
      }
    }
  }

  @override
  void didUpdateWidget(AssistantScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialContext != oldWidget.initialContext &&
        widget.initialContext != null) {
      _selectedContext = widget.initialContext;
    }
  }

  void _consumeContextLink(AssistantContextTarget target) {
    if (widget.initialContext == target) {
      // replace keeps this page's State; the consumed ID no longer survives
      // refresh in the browser URL.
      unawaited(
        GoRouter.maybeOf(context)
            ?.replace<void>(AppRoutes.assistantFor(widget.conversationId)),
      );
    }
  }

  void _removeContext(AssistantContextTarget target) {
    setState(() => _selectedContext = null);
    _consumeContextLink(target);
  }

  @override
  void dispose() {
    _cancel.cancel();
    _attachmentSession.cancel();
    _shareSession?.close();
    _uploadCancel?.cancel();
    if (_generation case final generation?) generation.close().ignore();
    _speech.dispose();
    _composer.dispose();
    _historyScroll.dispose();
    super.dispose();
  }

  void _start() => setState(() {
    _busy = true;
    _error = null;
    _savedOriginUnavailable = false;
  });

  Future<void> _load({String? cursor, AssistantHistoryOrigin? anchor}) async {
    if (_busy) return;
    final session = _cancel;
    final owner = assistantBookmarkOwner(ref);
    _start();
    try {
      final page = anchor != null
          ? await ref
                .read(assistantPinsApiProvider)
                .jump(
                  anchor.turnId,
                  session,
                  conversationId: widget.conversationId,
                )
          : await ref
                .read(assistantApiProvider)
                .history(
                  session,
                  cursor: cursor,
                  conversationId: widget.conversationId,
                );
      if (!mounted || session.isCancelled) return;
      setState(() {
        if (cursor == null) {
          if (_attachmentHistoryOwner != owner ||
              (_activeConversation != null &&
                  _activeConversation != page.conversationId)) {
            _clearScopedAttachments();
          }
          _attachmentHistoryOwner = owner;
          _anchor = anchor;
          _exchanges.clear();
          _resolvedActions.clear();
          _actionErrors.clear();
        }
        _exchanges.addAll(page.items);
        _pins = page.pins;
        _cursor = page.nextPage;
        _limit = page.messageMaxChars;
        _activeConversation = page.conversationId;
        _conversationTitle = page.conversationTitle;
        _photoLimit = page.photoLimit;
        _consentRequired = page.providerConsentRequired;
      });
      _speech.retainVisibleAnswers(_exchanges.map((exchange) => exchange.id));
      if (cursor == null && _historyScroll.hasClients) {
        _historyScroll.jumpTo(0);
      }
      if (anchor != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final origin = _pinnedOrigin.currentContext;
          if (mounted &&
              !session.isCancelled &&
              _anchor == anchor &&
              origin != null) {
            unawaited(Scrollable.ensureVisible(origin, alignment: 0.25));
          }
        });
      }
    } on Object catch (error) {
      if (!mounted || session.isCancelled) return;
      final failure = ApiFailure.from(error);
      setState(() {
        _error = error;
        _savedOriginUnavailable =
            anchor != null &&
            anchor == widget.initialOrigin &&
            failure is ProblemFailure &&
            failure.status == 404;
        if (anchor != null &&
            failure is ProblemFailure &&
            failure.status == 404) {
          final pins = _pins;
          if (pins != null) {
            _pins = AssistantPins(
              limit: pins.limit,
              items: pins.items
                  .where((pin) => pin.turnId != anchor.turnId)
                  .toList(),
            );
          }
        }
      });
    } finally {
      if (mounted && !session.isCancelled) setState(() => _busy = false);
    }
  }

  bool _isPinned(String turnId, AssistantMessagePart part) =>
      _pins?.items.any((pin) => pin.turnId == turnId && pin.part == part) ??
      false;

  Future<void> _togglePin(String turnId, AssistantMessagePart part) async {
    if (_busy || !ref.read(networkStatusProvider)) return;
    final pinned = !_isPinned(turnId, part);
    final intent = '$turnId:${part.toJson()}:$pinned';
    final session = _cancel;
    _start();
    try {
      final pins = await ref
          .read(assistantPinsApiProvider)
          .setPinned(
            turnId,
            part,
            pinned,
            _pinKeys.of(intent),
            session,
            conversationId: widget.conversationId,
          );
      if (!mounted || session.isCancelled) return;
      _pinKeys.done(intent);
      setState(() => _pins = pins);
    } on Object catch (error) {
      if (mounted && !session.isCancelled) setState(() => _error = error);
    } finally {
      if (mounted && !session.isCancelled) setState(() => _busy = false);
    }
  }

  Widget _pinControl(String turnId, AssistantMessagePart part, bool enabled) {
    final pinned = _isPinned(turnId, part);
    return IconButton(
      visualDensity: VisualDensity.compact,
      onPressed: enabled ? () => _togglePin(turnId, part) : null,
      icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
      tooltip: pinned
          ? context.l10n.assistantUnpinMessage
          : context.l10n.assistantPinMessage,
    );
  }

  String _pinPreview(AppLocalizations l10n, AssistantPin pin) =>
      pin.preview.isNotEmpty
      ? pin.preview
      : pin.part == AssistantMessagePart.prompt
      ? l10n.assistantPinnedPhoto
      : l10n.assistantPinnedReply;

  Widget _pinHeader(AssistantPins pins, bool enabled) {
    final l10n = context.l10n;
    return PopupMenuButton<AssistantPin>(
      enabled: enabled,
      tooltip: l10n.assistantPinnedMessages,
      onSelected: (pin) => _load(anchor: (turnId: pin.turnId, part: pin.part)),
      itemBuilder: (context) => [
        for (final pin in pins.items)
          PopupMenuItem(
            value: pin,
            child: Text(
              _pinPreview(l10n, pin),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      child: ListTile(
        leading: const Icon(Icons.push_pin_outlined),
        title: Text(
          '${l10n.assistantPinnedMessages} (${pins.items.length}/${pins.limit})',
        ),
        subtitle: Text(
          _pinPreview(l10n, pins.items.first),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.expand_more),
      ),
    );
  }

  void _clearScopedAttachments() {
    _attachmentSession.cancel();
    _attachmentSession = CancelToken();
    _reusedPhotos.clear();
  }

  bool _ownsAttachments(
    Object owner,
    String conversation,
    CancelToken session,
  ) =>
      mounted &&
      !session.isCancelled &&
      identical(owner, _attachmentHistoryOwner) &&
      identical(owner, assistantBookmarkOwner(ref)) &&
      conversation == _activeConversation;

  Future<void> _browseAttachments() async {
    final owner = _attachmentHistoryOwner;
    final conversation = _activeConversation;
    final session = _attachmentSession;
    if (owner == null ||
        conversation == null ||
        !_ownsAttachments(owner, conversation, session) ||
        _busy ||
        _pickingPhotos ||
        _editingPhoto ||
        ModalRoute.isCurrentOf(context) != true ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _watchOwnedDraft();
    final selected = await showCampusDialog<AssistantRetainedPhoto>(
      context: context,
      builder: (_) => AssistantAttachments(
        conversationId: conversation,
        owner: owner,
        sourceSession: session,
        canReuse:
            !_consentRequired &&
            _anchor == null &&
            _draftPhotoCount < _photoLimit,
        draftPhotoIds: _reusedPhotos.map((photo) => photo.id).toSet(),
      ),
    );
    if (!mounted ||
        !_ownsAttachments(owner, conversation, session) ||
        ModalRoute.isCurrentOf(context) != true ||
        _busy ||
        _pickingPhotos ||
        _editingPhoto ||
        _anchor != null ||
        _consentRequired ||
        !ref.read(networkStatusProvider) ||
        _draftPhotoCount >= _photoLimit ||
        selected == null ||
        _reusedPhotos.any((photo) => photo.id == selected.id)) {
      return;
    }
    setState(() {
      _reusedPhotos.add(selected);
      _photoError = null;
    });
  }

  Future<void> _pickPhotos() async {
    final remaining = _photoLimit - _draftPhotoCount;
    if (remaining <= 0 ||
        _busy ||
        _pickingPhotos ||
        _anchor != null ||
        _editingPhoto) {
      return;
    }
    final session = _cancel;
    setState(() {
      _pickingPhotos = true;
      _photoError = null;
    });
    try {
      final config = ref.read(photoConfigProvider);
      final max = config.maxBytes;
      final selections = await ref
          .read(photoPickerProvider)
          .gallery(limit: remaining);
      if (!mounted || session.isCancelled) return;
      final photos = <AssistantPhotoDraft>[];
      for (final photo in selections.take(remaining)) {
        final length = await photo.length();
        if (!mounted || session.isCancelled) return;
        if (length > max) {
          if (mounted && !session.isCancelled) {
            setState(
              () => _photoError = context.l10n.photoTooLarge(
                photo.name,
                (max / 1048576).floor(),
              ),
            );
          }
          continue;
        }
        final bytes = await photo.readAsBytes();
        if (!mounted || session.isCancelled) return;
        photos.add(
          AssistantPhotoDraft(
            photo.name,
            bytes,
            previewAllowed: canDecodeAssistantPhoto(bytes, config),
          ),
        );
      }
      if (mounted && !session.isCancelled) {
        setState(() => _photos.addAll(photos));
      }
    } on Object {
      if (mounted && !session.isCancelled) {
        setState(() => _photoError = context.l10n.assistantPhotoFailed);
      }
    } finally {
      if (mounted && !session.isCancelled) {
        setState(() => _pickingPhotos = false);
      }
    }
  }

  Future<void> _editPhoto(AssistantPhotoDraft photo) async {
    if (_busy ||
        _pickingPhotos ||
        _anchor != null ||
        _editingPhoto ||
        !photo.canEdit) {
      return;
    }
    final session = _cancel;
    setState(() => _editingPhoto = true);
    try {
      final config = ref.read(photoConfigProvider);
      final bytes = await showCampusDialog<Uint8List>(
        context: context,
        builder: (context) =>
            AssistantPhotoEditor(source: photo.bytes, config: config),
      );
      if (!mounted || session.isCancelled || bytes == null) return;
      final index = _photos.indexOf(photo);
      if (index < 0 || !photo.canEdit) return;
      setState(() {
        _photos[index] = AssistantPhotoDraft(
          'assistant-photo.png',
          bytes,
          previewAllowed: true,
        );
        _photoError = null;
      });
      // Drop the original composer thumbnail from the process-local cache.
      await ResizeImage.resizeIfNeeded(
        80,
        null,
        MemoryImage(photo.bytes),
      ).evict();
    } finally {
      if (mounted && !session.isCancelled) {
        setState(() => _editingPhoto = false);
      }
    }
  }

  Future<void> _send({bool includeAttachments = true}) async {
    if (_acceptedShareOwner != null &&
        _clearForeignShare(ref.read(authStatusProvider).asData?.value)) {
      return;
    }
    final session = _cancel;
    final sharedOwner = _acceptedShareOwner;
    final text = _composer.text.trim();
    final photos = includeAttachments
        ? List.of(_photos)
        : const <AssistantPhotoDraft>[];
    final reused = includeAttachments
        ? List.of(_reusedPhotos)
        : const <AssistantRetainedPhoto>[];
    final reusedIds = reused.map((photo) => photo.id).toList(growable: false);
    final owner = _attachmentHistoryOwner;
    final scopedConversation = _activeConversation;
    final attachmentSession = _attachmentSession;
    bool scopedRequestActive() =>
        reused.isEmpty ||
        (owner != null &&
            scopedConversation != null &&
            _ownsAttachments(owner, scopedConversation, attachmentSession));
    final target = includeAttachments ? _selectedContext : null;
    final preview = target == null
        ? null
        : ref
              .read(
                assistantContextPreviewProvider((
                  target: target,
                  conversationId: widget.conversationId,
                )),
              )
              .asData
              ?.value;
    if (!scopedRequestActive() ||
        (target != null && preview == null) ||
        !ref.read(networkStatusProvider) ||
        _busy ||
        _anchor != null ||
        _pickingPhotos ||
        _editingPhoto ||
        _limit == null ||
        _consentRequired ||
        (text.isEmpty &&
            ((photos.isEmpty && reused.isEmpty) || target != null)) ||
        text.runes.length > _limit!) {
      return;
    }
    final conversation = reused.isEmpty
        ? widget.conversationId
        : scopedConversation;
    final uploadCancel = photos.isEmpty ? null : CancelToken();
    _uploadCancel = uploadCancel;
    AssistantGeneration? generation;
    _start();
    setState(() {
      _prompt = text;
      _interrupted = null;
    });
    _composer.clear();
    var clearedRemotely = false;
    String requestIntent(List<String> ids) => jsonEncode([
      conversation,
      text,
      target?.kind.toJson(),
      target?.id,
      ids,
      if (reusedIds.isNotEmpty) reusedIds,
    ]);
    var intent = requestIntent(const <String>[]);
    var sent = false;
    try {
      final ids = <String>[];
      if (photos.isNotEmpty) {
        setState(() {
          _uploadingPhotos = true;
          _photoError = null;
        });
        final uploader = ref.read(assistantPhotosProvider);
        for (final photo in photos) {
          photo.beginUpload();
          ids.add(await uploader.upload(photo, uploadCancel!));
          if (!mounted ||
              session.isCancelled ||
              !_ownsShareSession(sharedOwner) ||
              !scopedRequestActive()) {
            return;
          }
          if (uploadCancel.isCancelled) {
            _composer.text = text;
            return;
          }
        }
        intent = requestIntent(ids);
      }
      if (!mounted ||
          session.isCancelled ||
          !_ownsShareSession(sharedOwner) ||
          !scopedRequestActive()) {
        return;
      }
      if (ModalRoute.isCurrentOf(context) == false) {
        _composer.text = text;
        return;
      }
      _uploadCancel = null;
      final api = ref.read(assistantApiProvider);
      final key = _sendKeys.of(intent);
      final active = AssistantGeneration(
        (cancel) => api.send(
          text,
          key,
          cancel,
          photoIds: ids,
          reusedPhotoIds: reusedIds,
          conversationId: conversation,
          context: target == null
              ? null
              : AssistantContextRef(kind: target.kind, id: target.id),
        ),
      );
      generation = active;
      setState(() {
        _uploadingPhotos = false;
        _generation = active;
        _generationAllowsEdit =
            includeAttachments ||
            (_draftPhotoCount == 0 && _selectedContext == null);
      });
      await active.run((update) {
        if (!mounted ||
            session.isCancelled ||
            !identical(_generation, active) ||
            active.stopped ||
            !_ownsShareSession(sharedOwner) ||
            !scopedRequestActive()) {
          return;
        }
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
              _reusedPhotos.removeWhere(reused.contains);
              sent = true;
              if (_selectedContext == target) _selectedContext = null;
          }
        });
      });
      if (sent &&
          target != null &&
          mounted &&
          !session.isCancelled &&
          _ownsShareSession(sharedOwner)) {
        _consumeContextLink(target);
      }
    } on Object catch (error) {
      if (!mounted ||
          session.isCancelled ||
          generation?.stopped == true ||
          !_ownsShareSession(sharedOwner) ||
          !scopedRequestActive()) {
        return;
      }
      _composer.text = text;
      if (uploadCancel?.isCancelled == true) return;
      final failure = ApiFailure.from(error);
      final code = failure is ProblemFailure ? failure.code : null;
      if (target != null &&
          failure is ProblemFailure &&
          failure.problem.status == 404) {
        ref.invalidate(
          assistantContextPreviewProvider((
            target: target,
            conversationId: widget.conversationId,
          )),
        );
      }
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
        _clearScopedAttachments();
        _speech.stop();
        if (_pins case final pins?) {
          _pins = AssistantPins(items: const [], limit: pins.limit);
        }
        _anchor = null;
        _cursor = null;
      }
    } finally {
      generation?.close().ignore();
      if (mounted && !session.isCancelled) {
        if (identical(_uploadCancel, uploadCancel)) _uploadCancel = null;
        setState(() {
          _busy = false;
          _uploadingPhotos = false;
          _generation = null;
          _prompt = null;
          _reply.clear();
          _readCalls.clear();
          _listingIds.clear();
        });
      }
    }
  }

  void _stop() {
    final generation = _generation;
    final prompt = _prompt;
    if (generation == null ||
        generation.stopped ||
        prompt == null ||
        prompt.isEmpty) {
      return;
    }
    setState(() {
      _interrupted = (
        prompt: prompt,
        answer: _reply.toString(),
        canEdit: _generationAllowsEdit,
      );
      _prompt = null;
    });
    generation.stop().ignore();
  }

  void _editForRetry(String prompt) {
    if (_busy ||
        _consentRequired ||
        !ref.read(networkStatusProvider) ||
        _composer.text.isNotEmpty) {
      return;
    }
    _composer.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
  }

  Future<bool> _resolve(
    AssistantActionCard card,
    AssistantDecision decision,
  ) async {
    if (_busy || !ref.read(networkStatusProvider)) return false;
    final session = _cancel;
    _start();
    final key = '${card.id}/${decision.name}';
    try {
      final result = await ref
          .read(assistantApiProvider)
          .resolve(
            card,
            decision,
            _actionKeys.of(key),
            session,
            conversationId: _activeConversation ?? widget.conversationId,
          );
      if (!mounted || session.isCancelled) return false;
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
          case 'publish_giveaway':
          case 'publish_help_request':
            refreshListings(ref);
          default:
            ref.invalidate(listingProvider(result.targetId));
        }
      }
      return true;
    } on Object catch (error) {
      if (!mounted || session.isCancelled) return false;
      final failure = ApiFailure.from(error);
      final message = failure is ProblemFailure
          ? failure.problem.detail ?? failure.problem.title
          : _failureMessage(context.l10n, error);
      setState(() => _actionErrors[card.id] = message);
      if (failure is ProblemFailure) {
        setState(() => _busy = false);
        await _load();
        if (mounted && !session.isCancelled) {
          setState(() => _actionErrors[card.id] = message);
        }
      }
      return false;
    } finally {
      if (mounted && !session.isCancelled) setState(() => _busy = false);
    }
  }

  Future<void> _editAction(AssistantActionCard card) async {
    if (!await _resolve(card, AssistantDecision.reject) || !mounted) return;
    if (card.listingPreview case final preview?
        when preview.kind == 'giveaway' || preview.kind == 'help') {
      final seed = AssistantListingSeed(card.id, preview);
      unawaited(context.push<void>(seed.path, extra: seed));
      return;
    }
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
    unawaited(_send(includeAttachments: false));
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
        _pickingPhotos ||
        _editingPhoto ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _start();
    final session = _cancel;
    const intent = 'clear';
    try {
      await ref
          .read(assistantApiProvider)
          .clear(
            _clearKeys.of(intent),
            session,
            conversationId: widget.conversationId,
          );
      if (!mounted || session.isCancelled) return;
      _clearKeys.done(intent);
      _resetAfterClear();
    } on Object catch (error) {
      if (mounted && !session.isCancelled) setState(() => _error = error);
    } finally {
      if (mounted && !session.isCancelled) setState(() => _busy = false);
    }
  }

  void _resetAfterClear({bool consumeLink = true}) {
    _sendKeys = MutationKeys();
    _speech.stop();
    final target = _selectedContext;
    setState(() {
      _selectedContext = null;
      _exchanges.clear();
      if (_pins case final pins?) {
        _pins = AssistantPins(items: const [], limit: pins.limit);
      }
      _anchor = null;
      _resolvedActions.clear();
      _actionErrors.clear();
      _photos.clear();
      _clearScopedAttachments();
      _photoError = null;
      _interrupted = null;
      _cursor = null;
    });
    if (consumeLink && target != null) _consumeContextLink(target);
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

  void _reviewSharedDraft(
    AssistantSharedDraft shared, {
    required bool add,
    bool previewAllowed = false,
  }) {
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
          _editingPhoto ||
          _anchor != null ||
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
    _watchOwnedDraft();
    if (image != null) {
      final name = context.l10n.assistantSharePhotoName;
      setState(() {
        _photoError = null;
        _photos.add(
          AssistantPhotoDraft(
            name,
            image.bytes,
            previewAllowed: previewAllowed,
          ),
        );
      });
    } else if (combined != null) {
      _composer.value = TextEditingValue(
        text: combined,
        selection: TextSelection.collapsed(offset: combined.length),
      );
    }
  }

  bool _sharedPhotoFits(AssistantSharedDraft shared) =>
      _draftPhotoCount < _photoLimit &&
      (shared.image?.bytes.length ?? 0) <=
          ref.read(photoConfigProvider).maxBytes;

  bool _ownsShareSession(Object? owner) =>
      owner == null ||
      identical(owner, _shareOwner(ref.read(authStatusProvider).asData?.value));

  void _watchOwnedDraft() {
    _shareSession ??= ref.listenManual(authStatusProvider, (_, next) {
      _clearForeignShare(next.asData?.value);
    });
  }

  bool _clearForeignShare(AuthenticationStatus? status) {
    final owner = _acceptedShareOwner ?? _attachmentHistoryOwner;
    if (owner == null || identical(owner, _shareOwner(status))) return false;
    _acceptedShareOwner = null;
    _attachmentHistoryOwner = null;
    _clearScopedAttachments();
    _uploadCancel?.cancel();
    _uploadCancel = null;
    if (_generation case final generation?) generation.close().ignore();
    _generation = null;
    _interrupted = null;
    _sendKeys = MutationKeys();
    _cancel.cancel();
    _cancel = CancelToken();
    final target = _selectedContext;
    final session = _cancel;
    _composer.clear();
    if (mounted) {
      setState(() {
        _prompt = null;
        _selectedContext = null;
        _reply.clear();
        _readCalls.clear();
        _listingIds.clear();
        _exchanges.clear();
        _photos.clear();
        _pins = null;
        _anchor = null;
        _cursor = null;
        _activeConversation = null;
        _conversationTitle = null;
        _resolvedActions.clear();
        _actionErrors.clear();
        _busy = false;
        _pickingPhotos = false;
        _editingPhoto = false;
        _uploadingPhotos = false;
        _error = null;
        _photoError = null;
        _limit = null;
        _photoLimit = 0;
        _speech.stop();
      });
      if (target != null && widget.initialContext == target) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !session.isCancelled &&
              _selectedContext == null &&
              ModalRoute.isCurrentOf(context) == true) {
            _consumeContextLink(target);
          }
        });
      }
    }
    return true;
  }

  Widget _sharedPhotoReview(
    AssistantSharedDraft shared,
    bool canCompose,
    bool previewAllowed,
  ) {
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
                child: previewAllowed
                    ? AssistantPhotoDraftThumbnail(
                        bytes: shared.image!.bytes,
                        fit: BoxFit.contain,
                        label: l10n.assistantSharePhotoName,
                      )
                    : const PhotoPlaceholder(),
              ),
              if (_limit != null && !fits) Text(l10n.assistantShareNoPhotoSlot),
              Wrap(
                spacing: CampusSpace.xs,
                children: [
                  FilledButton(
                    onPressed: canCompose && fits
                        ? () => _reviewSharedDraft(
                            shared,
                            add: true,
                            previewAllowed: previewAllowed,
                          )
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
    if (!mounted || _busy || _pickingPhotos || _editingPhoto) return;
    if (selection?.deleted == true) {
      _resetAfterClear(consumeLink: selection!.id == widget.conversationId);
    }
    if (selection == null || selection.id == widget.conversationId) {
      await _load();
      return;
    }
    if (!selection.deleted &&
        (_composer.text.trim().isNotEmpty ||
            _draftPhotoCount > 0 ||
            _selectedContext != null)) {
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
      if (!mounted ||
          _busy ||
          _pickingPhotos ||
          _editingPhoto ||
          confirmed != true) {
        return;
      }
    }
    context.replace(AppRoutes.assistantFor(selection.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    final online = ref.watch(networkStatusProvider);
    final bookmarkOwner = assistantBookmarkOwner(ref);
    final shared = ref.watch(assistantSharedDraftProvider);
    final shareOwner = shared == null
        ? null
        : _shareOwner(ref.watch(authStatusProvider).asData?.value);
    final sharedPhoto = shared?.image;
    final sharedPreviewAllowed =
        shared != null &&
        identical(shareOwner, shared.owner) &&
        sharedPhoto != null &&
        canDecodeAssistantPhoto(
          sharedPhoto.bytes,
          ref.watch(photoConfigProvider),
        );
    final canCompose =
        online &&
        _limit != null &&
        !_busy &&
        !_pickingPhotos &&
        _anchor == null &&
        !_editingPhoto &&
        !_consentRequired;
    final target = _selectedContext;
    final preview = target == null
        ? null
        : ref.watch(
            assistantContextPreviewProvider((
              target: target,
              conversationId: widget.conversationId,
            )),
          );
    final canSend =
        canCompose && (target == null || preview?.asData?.value != null);
    final interrupted = _interrupted;
    final latest = _exchanges.firstOrNull;
    // A completed exchange has no draft bytes to restore. Never present a
    // text-only retry as a retry of a prompt that included photos.
    final retryPrompt = interrupted != null
        ? (interrupted.canEdit ? interrupted.prompt : null)
        : (latest != null &&
                  latest.prompt.isNotEmpty &&
                  (latest.photoIds?.isEmpty ?? true) &&
                  latest.hasContext != true &&
                  target == null &&
                  _draftPhotoCount == 0
              ? latest.prompt
              : null);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _conversationTitle ?? l10n.assistantTitle,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (bookmarkOwner != null &&
              identical(bookmarkOwner, _attachmentHistoryOwner) &&
              _activeConversation != null)
            IconButton(
              onPressed: online && !_busy && !_pickingPhotos && !_editingPhoto
                  ? _browseAttachments
                  : null,
              icon: const Icon(Icons.photo_library_outlined),
              tooltip: l10n.assistantSavedPhotos,
            ),
          IconButton(
            onPressed: !online || _busy || _pickingPhotos || _editingPhoto
                ? null
                : () => context.push(AppRoutes.temporaryAssistant),
            icon: const Icon(Icons.visibility_off_outlined),
            tooltip: l10n.assistantTemporaryTitle,
          ),
          IconButton(
            onPressed:
                !online ||
                    _busy ||
                    _pickingPhotos ||
                    _editingPhoto ||
                    bookmarkOwner == null
                ? null
                : () => context.push(
                    AppRoutes.assistantSaved,
                    extra: bookmarkOwner,
                  ),
            icon: const Icon(Icons.bookmarks_outlined),
            tooltip: l10n.assistantBookmarks,
          ),
          IconButton(
            onPressed: !online || _busy || _pickingPhotos || _editingPhoto
                ? null
                : _chooseConversation,
            icon: const Icon(Icons.forum_outlined),
            tooltip: l10n.assistantConversations,
          ),
          IconButton(
            onPressed:
                !online ||
                    _busy ||
                    _pickingPhotos ||
                    _editingPhoto ||
                    _limit == null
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
            if (_pins case final pins? when pins.items.isNotEmpty)
              _pinHeader(pins, online && !_busy),
            if (_anchor != null)
              TextButton(
                onPressed: online && !_busy ? _load : null,
                child: Text(l10n.assistantPinsLatest),
              ),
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
                message: _savedOriginUnavailable
                    ? l10n.assistantBookmarkUnavailable
                    : _failureMessage(l10n, error),
                tone: NoticeTone.error,
                action: online && _limit == null
                    ? TextButton(
                        onPressed: _savedOriginUnavailable
                            ? _load
                            : () => _load(anchor: widget.initialOrigin),
                        child: Text(
                          _savedOriginUnavailable
                              ? l10n.assistantBookmarkLatest
                              : l10n.errorRetry,
                        ),
                      )
                    : null,
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  controller: _historyScroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  reverse: true,
                  padding: CampusSpace.page,
                  children: [
                    if (interrupted != null)
                      _ExchangeView(
                        prompt: interrupted.prompt,
                        answer: interrupted.answer,
                        readCalls: const [],
                        listingIds: const [],
                        details: [Text(l10n.assistantResponseStopped)],
                      ),
                    if (_prompt case final prompt?)
                      _ExchangeView(
                        prompt: prompt,
                        answer: _reply.toString(),
                        readCalls: _readCalls,
                        listingIds: _listingIds,
                      ),
                    for (final exchange in _exchanges)
                      _ExchangeView(
                        promptPin: _pins == null
                            ? null
                            : _pinControl(
                                exchange.id,
                                AssistantMessagePart.prompt,
                                online && !_busy,
                              ),
                        answerPin: _pins == null || exchange.prompt.isEmpty
                            ? null
                            : _pinControl(
                                exchange.id,
                                AssistantMessagePart.answer,
                                online && !_busy,
                              ),
                        promptBookmark:
                            exchange.prompt.trim().isEmpty &&
                                (exchange.photoIds?.isEmpty ?? true)
                            ? null
                            : AssistantBookmarkButton(
                                turnId: exchange.id,
                                part: AssistantBookmarkPart.prompt,
                                enabled: online && !_busy,
                              ),
                        answerBookmark:
                            exchange.prompt.trim().isEmpty ||
                                exchange.answer.trim().isEmpty
                            ? null
                            : AssistantBookmarkButton(
                                turnId: exchange.id,
                                part: AssistantBookmarkPart.answer,
                                enabled: online && !_busy,
                              ),
                        selectedPart: _anchor?.turnId == exchange.id
                            ? _anchor?.part
                            : null,
                        selectedPartKey: _anchor?.turnId == exchange.id
                            ? _pinnedOrigin
                            : null,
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
                    if (_exchanges.isEmpty &&
                        _prompt == null &&
                        interrupted == null)
                      if (_limit case final limit?)
                        _emptyConversation(l10n, canCompose, limit),
                  ],
                ),
              ),
            ),
            if (target != null && !_consentRequired)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: CampusSpace.lg),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    avatar: const Icon(Icons.link),
                    label: Text(
                      preview?.asData?.value.title ??
                          (preview?.isLoading == true
                              ? l10n.assistantContextLoading
                              : l10n.assistantContextUnavailable),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    deleteButtonTooltipMessage: l10n.assistantContextRemove,
                    onDeleted: _busy || _editingPhoto
                        ? null
                        : () => _removeContext(target),
                  ),
                ),
              ),
            if (shared != null && identical(shareOwner, shared.owner))
              if (shared.image == null)
                _sharedTextReview(shared, canCompose)
              else
                _sharedPhotoReview(shared, canCompose, sharedPreviewAllowed),
            if (_photoError case final message?)
              InlineNotice(message: message, tone: NoticeTone.error),
            if (_draftPhotoCount > 0)
              Wrap(
                spacing: CampusSpace.sm,
                children: [
                  if (bookmarkOwner != null &&
                      identical(bookmarkOwner, _attachmentHistoryOwner))
                    for (final photo in _reusedPhotos)
                      InputChip(
                        avatar: const Icon(Icons.image_outlined),
                        label: Text(l10n.assistantPhoto),
                        onDeleted: !_busy && !_pickingPhotos && !_editingPhoto
                            ? () => setState(() {
                                _reusedPhotos.remove(photo);
                                _photoError = null;
                              })
                            : null,
                        deleteButtonTooltipMessage: l10n.photoRemove,
                      ),
                  for (final photo in _photos)
                    InputChip(
                      tooltip: photo.canEdit ? l10n.assistantPhotoEdit : null,
                      onPressed:
                          !_busy &&
                              !_pickingPhotos &&
                              _anchor == null &&
                              !_editingPhoto &&
                              photo.canEdit
                          ? () => _editPhoto(photo)
                          : null,
                      avatar: photo.previewAllowed
                          ? AssistantPhotoDraftThumbnail(
                              bytes: photo.bytes,
                              fit: BoxFit.cover,
                            )
                          : const PhotoPlaceholder(),
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: CampusSpace.xs,
                          children: [
                            Flexible(
                              child: Text(
                                photo.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (photo.canEdit)
                              const Icon(Icons.edit_outlined, size: 16),
                          ],
                        ),
                      ),
                      onDeleted: !_busy && !_pickingPhotos && !_editingPhoto
                          ? () => setState(() {
                              _photos.remove(photo);
                              _photoError = null;
                            })
                          : null,
                      deleteButtonTooltipMessage: l10n.photoRemove,
                    ),
                ],
              ),
            if (canCompose && retryPrompt != null)
              ValueListenableBuilder(
                valueListenable: _composer,
                builder: (context, value, _) => TextButton(
                  onPressed: value.text.isEmpty
                      ? () => _editForRetry(retryPrompt)
                      : null,
                  child: Text(l10n.assistantEditAndRetry),
                ),
              ),
            if (!_consentRequired)
              Padding(
                padding: CampusSpace.page,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_photoLimit > 0)
                      IconButton(
                        onPressed: canCompose && _draftPhotoCount < _photoLimit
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
                    if (_generation != null && (_prompt?.isNotEmpty ?? false))
                      IconButton.filled(
                        onPressed: _stop,
                        tooltip: l10n.assistantStop,
                        icon: const Icon(Icons.stop),
                      )
                    else
                      ValueListenableBuilder(
                        valueListenable: _composer,
                        builder: (context, value, _) => IconButton.filled(
                          onPressed:
                              canSend &&
                                  (value.text.trim().isNotEmpty ||
                                      (target == null && _draftPhotoCount > 0))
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
  ProblemFailure(code: ProblemCode.assistantPinLimit) => l10n.assistantPinLimit,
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
    this.promptPin,
    this.answerPin,
    this.promptBookmark,
    this.answerBookmark,
    this.selectedPart,
    this.selectedPartKey,
  });

  final String prompt;
  final List<String> photoIds;
  final String answer;
  final List<String> readCalls;
  final List<String> listingIds;
  final Widget? speech;
  final bool exportable;
  final List<Widget> details;
  final Widget? promptPin;
  final Widget? answerPin;
  final Widget? promptBookmark;
  final Widget? answerBookmark;
  final AssistantMessagePart? selectedPart;
  final Key? selectedPartKey;

  Widget _label(
    BuildContext context,
    String title,
    AssistantMessagePart part,
    Widget? pin,
    Widget? bookmark,
  ) {
    final theme = Theme.of(context);
    return ColoredBox(
      key: selectedPart == part ? selectedPartKey : null,
      color: selectedPart == part
          ? theme.colorScheme.secondaryContainer
          : Colors.transparent,
      child: Row(
        mainAxisAlignment: part == AssistantMessagePart.prompt
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.labelLarge),
          ?pin,
          ?bookmark,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label(
            context,
            l10n.assistantYou,
            AssistantMessagePart.prompt,
            promptPin,
            promptBookmark,
          ),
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
              details.isNotEmpty ||
              answerPin != null ||
              answerBookmark != null) ...[
            const SizedBox(height: CampusSpace.md),
            _label(
              context,
              l10n.assistantTitle,
              AssistantMessagePart.answer,
              answerPin,
              answerBookmark,
            ),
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

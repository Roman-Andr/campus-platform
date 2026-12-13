import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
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
import '../../listings/presentation/create_listing_screen.dart';
import '../../listings/presentation/help_screen.dart';
import '../../listings/presentation/status_labels.dart';
import '../application/assistant_share.dart';
import '../application/assistant_share_document.dart';
import '../data/assistant_api.dart';
import '../data/assistant_conversation_api.dart';
import '../data/assistant_generation.dart';
import '../data/assistant_photo_raster.dart';
import '../data/assistant_photos.dart';
import '../data/assistant_pins_api.dart';
import '../data/assistant_quotes_api.dart';
import 'assistant_action_view.dart';
import 'assistant_answer_export.dart';
import 'assistant_attachments.dart';
import 'assistant_bookmarks.dart';
import 'assistant_branch_dialog.dart';
import 'assistant_consent.dart';
import 'assistant_context.dart';
import 'assistant_conversations.dart';
import 'assistant_dictation.dart';
import 'assistant_document.dart';
import 'assistant_markdown.dart';
import 'assistant_photo_draft_thumbnail.dart';
import 'assistant_photo_editor.dart';
import 'assistant_photo_view.dart';
import 'assistant_quote.dart';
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
  Object? _draftSessionOwner;
  Object? _historyOwner;
  ProviderSubscription<AsyncValue<AuthenticationStatus>>? _draftAuthWatcher;
  var _cancel = CancelToken();
  final _speech = AssistantSpeechController();
  final _historyScroll = ScrollController();
  final _pinnedOrigin = GlobalKey();
  final _pinKeys = MutationKeys();
  final _branchKeys = MutationKeys();
  Object? _branchHistoryOwner;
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
  AssistantDocumentDraft? _document;
  AssistantQuoteDraft? _quote;
  bool _choosingDraftAttachment = false;
  Route<dynamic>? _privateDraftRoute;
  CancelToken? _sharedDocumentPreviewCancel;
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
      _stop();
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
    _sharedDocumentPreviewCancel?.cancel();
    final modal = _privateDraftRoute;
    if (modal != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (modal.isActive) modal.navigator?.removeRoute(modal);
      });
    }
    _draftAuthWatcher?.close();
    _attachmentSession.cancel();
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
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final branchOwner = assistantBookmarkOwner(ref);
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
      if (!mounted ||
          session.isCancelled ||
          !identical(
            owner,
            ref.read(authStorageProvider).current?.sessionIdentity,
          )) {
        return;
      }
      if (owner != null) _watchContentSession();
      setState(() {
        _historyOwner = owner;
        if (_quote?.conversationId != page.conversationId) _quote = null;
        if (cursor == null) {
          _branchHistoryOwner =
              identical(branchOwner, assistantBookmarkOwner(ref))
              ? branchOwner
              : null;
          if (_attachmentHistoryOwner != owner ||
              (_activeConversation != null &&
                  _activeConversation != page.conversationId)) {
            _clearScopedAttachments();
          }
          _attachmentHistoryOwner = owner;
          // History does not identify the request that produced each turn.
          // Keep the interrupted draft and its retry key until a send receipt
          // identifies the completed exchange, or the user clears the draft.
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
      if (anchor == null &&
          widget.conversationId != null &&
          failure is ProblemFailure &&
          failure.status == 404) {
        _resetAfterClear(consumeLink: false);
        context.replace(AppRoutes.assistant);
        return;
      }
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

  Future<void> _pickQuote(AssistantExchange exchange) async {
    final session = _cancel;
    final owner = _historyOwner;
    final conversation = _activeConversation;
    if (owner == null || conversation == null) return;
    bool ownsSource() =>
        mounted &&
        !session.isCancelled &&
        _ownsDraftSession(owner) &&
        identical(owner, _historyOwner) &&
        _activeConversation == conversation &&
        _exchanges.any((entry) => entry.id == exchange.id);
    if (!ownsSource() ||
        _choosingDraftAttachment ||
        _busy ||
        _pickingPhotos ||
        _editingPhoto ||
        _anchor != null ||
        _consentRequired ||
        ModalRoute.isCurrentOf(context) != true ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _bindDraftSession(owner);
    final l10n = context.l10n;
    setState(() => _choosingDraftAttachment = true);
    try {
      final response = await ref
          .read(assistantQuotesApiProvider)
          .fragments(
            conversationId: conversation,
            turnId: exchange.id,
            cancel: session,
          );
      if (!mounted ||
          !ownsSource() ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      if (response.version != AssistantQuoteFragmentsVersion.v1 ||
          response.fragments.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.assistantQuoteUnavailable)));
        return;
      }
      final selected = await _showPrivateDraftDialog<AssistantQuoteDraft>(
        session,
        builder: (_) => AssistantQuoteDialog(
          conversationId: conversation,
          turnId: exchange.id,
          fragments: response.fragments,
        ),
      );
      if (mounted &&
          ownsSource() &&
          ModalRoute.isCurrentOf(context) == true &&
          selected != null) {
        setState(() => _quote = selected);
      }
    } on Object catch (error) {
      if (!mounted ||
          !ownsSource() ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_failureMessage(l10n, error))));
    } finally {
      if (mounted && !session.isCancelled && _ownsDraftSession(owner)) {
        setState(() => _choosingDraftAttachment = false);
      }
    }
  }

  Future<void> _addDocument() async {
    if (_choosingDraftAttachment ||
        _pickingPhotos ||
        _editingPhoto ||
        _anchor != null ||
        _consentRequired ||
        _busy ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    final status = ref.read(authStatusProvider).asData?.value;
    if (_clearForeignDraft(status)) return;
    final owner = _shareOwner(status);
    if (owner == null) return;
    _bindDraftSession(owner);
    final session = _cancel;
    final l = context.l10n;
    bool ownsSession() => !session.isCancelled && _ownsDraftSession(owner);
    setState(() => _choosingDraftAttachment = true);
    try {
      final confirmed = await showCampusDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l.assistantDocumentChoose),
          content: Text(l.assistantDocumentUploadDisclosure),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l.consentCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l.assistantDocumentChoose),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          !ownsSession() ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final file = await ref.read(assistantDocumentPickerProvider)(
        context.l10n.assistantDocumentTypes,
      );
      if (file == null ||
          !mounted ||
          !ownsSession() ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final format = assistantDocumentFormat(file);
      final bytes = await readAssistantDocument(file, session);
      if (!mounted ||
          !ownsSession() ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final preview = await ref.read(assistantDocumentPreviewProvider)(
        fileFormat: format,
        body: bytes,
        cancelToken: session,
      );
      if (!mounted ||
          !ownsSession() ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final draft = await _showPrivateDraftDialog<AssistantDocumentDraft>(
        session,
        builder: (_) =>
            AssistantDocumentDialog(name: file.name, preview: preview),
      );
      if (mounted &&
          ownsSession() &&
          draft != null &&
          ModalRoute.isCurrentOf(context) != false) {
        setState(() => _document = draft);
      }
    } on Object catch (error) {
      if (!mounted || !ownsSession()) return;
      final failure = ApiFailure.from(error);
      final status = failure is ProblemFailure ? failure.problem.status : null;
      final message = switch (error) {
        AssistantDocumentFailure(tooLarge: true) => l.assistantDocumentTooLarge,
        AssistantDocumentFailure() => l.assistantDocumentNoText,
        _ when status == 413 => l.assistantDocumentTooLarge,
        _ when status == 415 || status == 422 => l.assistantDocumentNoText,
        _ => _failureMessage(l, error),
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && ownsSession()) {
        setState(() => _choosingDraftAttachment = false);
      }
    }
  }

  Future<void> _showSelectedDocument(AssistantDocumentDraft draft) async {
    final status = ref.read(authStatusProvider).asData?.value;
    if (_clearForeignDraft(status) || _draftSessionOwner == null) return;
    await _showPrivateDraftDialog<void>(
      _cancel,
      builder: (context) => AlertDialog(
        title: Text(draft.name),
        scrollable: true,
        content: SelectableText(draft.excerpt),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.consentCancel),
          ),
        ],
      ),
    );
  }

  Future<void> _previewSharedDocument(AssistantSharedDraft shared) async {
    final offer = shared.document;
    final status = ref.read(authStatusProvider).asData?.value;
    final owner = _shareOwner(status);
    if (offer == null ||
        owner == null ||
        !identical(owner, shared.owner) ||
        _clearForeignDraft(status) ||
        _choosingDraftAttachment ||
        _document != null ||
        _busy ||
        _pickingPhotos ||
        _editingPhoto ||
        _consentRequired ||
        _anchor != null ||
        !ref.read(networkStatusProvider) ||
        ModalRoute.isCurrentOf(context) != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final inbox = ref.read(assistantSharedDraftProvider.notifier);
    if (!inbox.dismiss(shared, owner)) return;
    _bindDraftSession(owner);
    final session = _cancel;
    final request = CancelToken();
    _sharedDocumentPreviewCancel = request;
    Route<dynamic>? sharedModal;
    final foreground = AppLifecycleListener(
      onInactive: () {
        request.cancel();
        offer.discard().ignore();
        final modal = sharedModal;
        if (modal != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (modal.isActive) modal.navigator?.removeRoute(modal);
          });
        }
      },
    );
    final l = context.l10n;
    bool current() =>
        mounted &&
        !request.isCancelled &&
        !session.isCancelled &&
        identical(session, _cancel) &&
        _ownsDraftSession(owner) &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    bool visible() => current() && ModalRoute.isCurrentOf(context) == true;
    setState(() => _choosingDraftAttachment = true);
    try {
      final format = switch (offer.mime) {
        'application/pdf' => AssistantDocumentFormat.pdf,
        'text/plain' => AssistantDocumentFormat.txt,
        _ => AssistantDocumentFormat.docx,
      };
      final preview = await _extractSharedDocument(
        offer,
        format,
        request,
        visible,
      );
      if (preview == null || !visible()) return;
      final draft = await _showPrivateDraftDialog<AssistantDocumentDraft>(
        request,
        onRoute: (modal) => sharedModal = modal,
        builder: (_) => AssistantDocumentDialog(
          name: l.assistantDocumentPreview,
          preview: preview,
        ),
      );
      if (visible() && draft != null && _document == null) {
        setState(() => _document = draft);
      }
    } on Object catch (error) {
      if (!mounted || !visible()) return;
      final failure = ApiFailure.from(error);
      final status = failure is ProblemFailure ? failure.problem.status : null;
      final message = switch (error) {
        AssistantSharedDocumentUnavailable() =>
          l.assistantShareDocumentUnavailable,
        _ when status == 413 => l.assistantDocumentTooLarge,
        _ when status == 415 || status == 422 => l.assistantDocumentNoText,
        _ => _failureMessage(l, error),
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      offer.discard().ignore();
      foreground.dispose();
      if (identical(_sharedDocumentPreviewCancel, request)) {
        _sharedDocumentPreviewCancel = null;
        if (mounted && identical(session, _cancel)) {
          setState(() => _choosingDraftAttachment = false);
        }
      }
    }
  }

  Future<AssistantDocumentPreview?> _extractSharedDocument(
    AssistantSharedDocumentOffer offer,
    AssistantDocumentFormat format,
    CancelToken request,
    bool Function() visible,
  ) async {
    final bytes = await offer.read();
    if (!visible()) return null;
    if (bytes == null) throw const AssistantSharedDocumentUnavailable();
    return ref.read(assistantDocumentPreviewProvider)(
      fileFormat: format,
      body: bytes,
      cancelToken: request,
    );
  }

  Future<T?> _showPrivateDraftDialog<T>(
    CancelToken session, {
    required WidgetBuilder builder,
    void Function(Route<dynamic>)? onRoute,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final gone = Completer<void>();
    unawaited(
      session.whenCancel.then((_) {
        if (!gone.isCompleted) gone.complete();
      }),
    );
    final modal = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (context) => FutureBuilder(
        future: gone.future,
        builder: (context, _) =>
            session.isCancelled ? const SizedBox.shrink() : builder(context),
      ),
    );
    _privateDraftRoute = modal;
    onRoute?.call(modal);
    try {
      return await navigator.push(modal);
    } finally {
      if (!gone.isCompleted) gone.complete();
      if (identical(_privateDraftRoute, modal)) _privateDraftRoute = null;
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
      identical(owner, _historyOwner) &&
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
        _choosingDraftAttachment ||
        ModalRoute.isCurrentOf(context) != true ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _watchContentSession();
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
        _choosingDraftAttachment ||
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
        _choosingDraftAttachment ||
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
    if (_clearForeignDraft(ref.read(authStatusProvider).asData?.value)) return;
    final session = _cancel;
    final draftOwner = _draftSessionOwner ?? _historyOwner;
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
    final document = includeAttachments ? _document : null;
    final quote = includeAttachments ? _quote : null;
    if (quote != null &&
        (_activeConversation != quote.conversationId || draftOwner == null)) {
      return;
    }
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
        photos.any((photo) => photo.rejected) ||
        (target != null && preview == null) ||
        !ref.read(networkStatusProvider) ||
        _busy ||
        _anchor != null ||
        _pickingPhotos ||
        _editingPhoto ||
        _choosingDraftAttachment ||
        _limit == null ||
        _consentRequired ||
        (text.isEmpty &&
            ((photos.isEmpty && reused.isEmpty) ||
                target != null ||
                document != null ||
                quote != null)) ||
        text.runes.length > _limit!) {
      return;
    }
    final conversation =
        quote?.conversationId ??
        (reused.isEmpty ? widget.conversationId : scopedConversation);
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
      document?.selectionId,
      if (quote != null) quote.locator.toJson(),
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
          ids.add(await photo.uploadWith(uploader, uploadCancel!));
          if (!mounted ||
              session.isCancelled ||
              !_ownsDraftSession(draftOwner) ||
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
          !_ownsDraftSession(draftOwner) ||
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
          documentExcerpt: document?.excerpt,
          quote: quote?.locator,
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
            (_draftPhotoCount == 0 &&
                _selectedContext == null &&
                _document == null &&
                _quote == null);
      });
      await active.run((update) {
        if (!mounted ||
            session.isCancelled ||
            !identical(_generation, active) ||
            active.stopped ||
            !_ownsDraftSession(draftOwner) ||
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
              final documentExcluded = exchange.actionNotices?.any(
                (note) => note.documentExcluded == true,
              );
              if (_document == document && documentExcluded != true) {
                _document = null;
              }
              if (_quote == quote) _quote = null;
          }
        });
      });
      if (sent &&
          target != null &&
          mounted &&
          !session.isCancelled &&
          _ownsDraftSession(draftOwner)) {
        _consumeContextLink(target);
      }
    } on Object catch (error) {
      if (!mounted ||
          session.isCancelled ||
          generation?.stopped == true ||
          !_ownsDraftSession(draftOwner) ||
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
          _photoError = error is AssistantPhotoRejected
              ? null
              : context.l10n.assistantPhotoFailed;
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
        _quote = null;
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
    if (generation == null || generation.stopped) return;
    // Photo-only sends already retain the attachment in the composer.
    if (prompt != null && prompt.isNotEmpty) {
      setState(() {
        _interrupted = (
          prompt: prompt,
          answer: _reply.toString(),
          canEdit: _generationAllowsEdit,
        );
        _prompt = null;
      });
    }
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

  bool _ownsDraftAction(
    Object owner,
    CancelToken session,
    String conversationId,
    AssistantActionCard card,
  ) =>
      mounted &&
      !session.isCancelled &&
      identical(session, _cancel) &&
      identical(owner, _historyOwner) &&
      identical(
        owner,
        ref.read(authStorageProvider).current?.sessionIdentity,
      ) &&
      (_activeConversation ?? widget.conversationId) == conversationId &&
      _exchanges.any(
        (exchange) => (exchange.actions ?? const <AssistantActionCard>[]).any(
          (candidate) =>
              candidate.id == card.id &&
              candidate.operation == card.operation &&
              candidate.parameters.photoId == card.parameters.photoId,
        ),
      );

  Future<void> _openPhotoDraft(AssistantActionCard original) async {
    final owner = _historyOwner;
    final session = _cancel;
    final conversationId = _activeConversation ?? widget.conversationId;
    final card = _resolvedActions[original.id] ?? original;
    final kind = assistantPhotoDraftKind(card.operation);
    if (owner == null ||
        conversationId == null ||
        _busy ||
        !ref.read(networkStatusProvider) ||
        kind == null ||
        card.state != ActionState.executed) {
      return;
    }
    bool owns() => _ownsDraftAction(owner, session, conversationId, card);
    bool visible() => owns() && ModalRoute.isCurrentOf(context) == true;
    if (!visible()) return;
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    _start();
    try {
      final api = ref.read(campusApiProvider);
      final viewer = await api.profile.getMe(cancelToken: session);
      if (!visible()) return;
      final listing = await api.listings.getListing(
        listingId: card.targetId,
        cancelToken: session,
      );
      if (!visible()) return;
      if (listing.id != card.targetId ||
          listing.authorId != viewer.id ||
          listing.kind != kind ||
          listing.status != ListingStatus.draft ||
          (kind == 'help' &&
              listing.version != card.parameters.listingVersion)) {
        setState(
          () => _actionErrors[card.id] = l10n.assistantPhotoDraftUnavailable,
        );
        return;
      }
      setState(() => _actionErrors.remove(card.id));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            allowSnapshotting: false,
            builder: (_) => FutureBuilder<DioException>(
              future: session.whenCancel,
              builder: (context, _) => owns()
                  ? kind == 'help'
                        ? CreateHelpScreen.forPhotoDraft(listing, session)
                        : CreateListingScreen(initial: listing)
                  : Scaffold(appBar: AppBar(leading: const BackButton())),
            ),
          ),
        ),
      );
    } on Object catch (error) {
      if (visible()) {
        setState(() => _actionErrors[card.id] = _failureMessage(l10n, error));
      }
    } finally {
      if (owns()) setState(() => _busy = false);
    }
  }

  Future<bool> _resolve(
    AssistantActionCard card,
    AssistantDecision decision, {
    List<String>? galleryOrder,
    CancelToken? gallerySession,
    Object? galleryOwner,
    String? galleryConversation,
  }) async {
    final session = gallerySession ?? _cancel;
    final privateDraft = assistantPhotoDraftKind(card.operation) != null;
    final meeting = card.parameters.meetingSize != null;
    final route = privateDraft || meeting ? ModalRoute.of(context) : null;
    bool ownsMeeting() =>
        gallerySession != null &&
        identical(session, _cancel) &&
        galleryOwner != null &&
        identical(galleryOwner, _historyOwner) &&
        identical(
          galleryOwner,
          ref.read(authStorageProvider).current?.sessionIdentity,
        ) &&
        _ownsDraftSession(galleryOwner) &&
        galleryConversation != null &&
        galleryConversation == _activeConversation &&
        _anchor == null &&
        _exchanges.any(
          (exchange) =>
              exchange.actions?.any(
                (candidate) =>
                    candidate.id == card.id &&
                    candidate.operation == card.operation &&
                    candidate.targetId == card.targetId &&
                    candidate.parameters.meetingSize ==
                        card.parameters.meetingSize,
              ) ??
              false,
        );
    bool active() =>
        mounted &&
        !session.isCancelled &&
        (privateDraft
            ? galleryOwner != null &&
                  galleryConversation != null &&
                  card.parameters.photoId != null &&
                  _ownsDraftAction(
                    galleryOwner,
                    session,
                    galleryConversation,
                    card,
                  )
            : meeting
            ? ownsMeeting()
            : gallerySession == null ||
                  (galleryConversation ==
                          (_activeConversation ?? widget.conversationId) &&
                      identical(
                        galleryOwner,
                        ref.read(authStorageProvider).current?.sessionIdentity,
                      )));
    bool canApply() =>
        active() &&
        (!(privateDraft || meeting) || route?.isCurrent == true) &&
        (!meeting ||
            (WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed &&
                !_choosingDraftAttachment &&
                _privateDraftRoute == null &&
                _sharedDocumentPreviewCancel == null &&
                !_pickingPhotos &&
                !_editingPhoto &&
                _uploadCancel == null));
    if (!canApply() || _busy || !ref.read(networkStatusProvider)) return false;
    final l10n = context.l10n;
    _start();
    final key = privateDraft
        ? '${card.id}/${decision.name}/$galleryConversation/${card.parameters.photoId}'
        : galleryOrder == null
        ? '${card.id}/${decision.name}'
        : '${card.id}/gallery/${galleryOrder.join(",")}';
    try {
      final conversationId = _activeConversation ?? widget.conversationId;
      final result = galleryOrder == null
          ? await ref
                .read(assistantApiProvider)
                .resolve(
                  card,
                  decision,
                  _actionKeys.of(key),
                  session,
                  conversationId: conversationId,
                )
          : await ref
                .read(campusApiProvider)
                .assistant
                .selectAssistantGalleryOrder(
                  actionId: card.id,
                  conversationId: conversationId,
                  body: GallerySelection(fileIds: galleryOrder),
                  options: Options(
                    headers: {idempotencyKeyHeader: _actionKeys.of(key)},
                  ),
                  cancelToken: session,
                );
      if (!canApply()) return false;
      if (privateDraft &&
          (result.id != card.id ||
              result.operation != card.operation ||
              result.parameters.photoId != card.parameters.photoId)) {
        setState(
          () => _actionErrors[card.id] = l10n.assistantPhotoDraftUnavailable,
        );
        return false;
      }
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
          case assistantGiveawayPhotoDraftOperation:
          case assistantHelpPhotoDraftOperation:
            break;
          case 'edit_own_listing_gallery':
          case 'edit_own_listing_text':
          case 'attach_assistant_photo':
          case 'publish_giveaway':
          case 'publish_help_request':
            refreshListings(ref);
          default:
            ref.invalidate(listingProvider(result.targetId));
        }
      }
      return true;
    } on Object catch (error) {
      if (!canApply()) return false;
      final failure = ApiFailure.from(error);
      final message = failure is ProblemFailure
          ? failure.problem.detail ?? failure.problem.title
          : _failureMessage(l10n, error);
      setState(() => _actionErrors[card.id] = message);
      if (failure is ProblemFailure) {
        setState(() => _busy = false);
        await _load();
        if (canApply()) {
          setState(() => _actionErrors[card.id] = message);
        }
      }
      return false;
    } finally {
      if (active()) setState(() => _busy = false);
    }
  }

  Future<void> _checkPhotoStatus(AssistantActionCard card) async {
    final session = _cancel;
    await _load();
    if (!mounted || session.isCancelled) return;
    final completed = _exchanges.any(
      (exchange) =>
          exchange.actions?.any(
            (action) =>
                action.id == card.id && action.state == ActionState.executed,
          ) ??
          false,
    );
    if (completed) refreshListings(ref);
  }

  Future<void> _selectMeetingOption(
    AssistantExchange exchange,
    AssistantMeetingChoice choice,
  ) async {
    if (_busy ||
        _anchor != null ||
        _pickingPhotos ||
        _editingPhoto ||
        _uploadCancel != null ||
        _choosingDraftAttachment ||
        _privateDraftRoute != null ||
        _sharedDocumentPreviewCancel != null ||
        !choice.expiresAt.isAfter(DateTime.now()) ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    if (_clearForeignDraft(ref.read(authStatusProvider).asData?.value)) return;
    final session = _cancel;
    final owner = _historyOwner;
    final conversation = _activeConversation;
    final route = ModalRoute.of(context);
    bool ownsSelection() =>
        mounted &&
        !session.isCancelled &&
        identical(session, _cancel) &&
        owner != null &&
        identical(owner, _historyOwner) &&
        identical(
          owner,
          ref.read(authStorageProvider).current?.sessionIdentity,
        ) &&
        _ownsDraftSession(owner) &&
        conversation != null &&
        conversation == _activeConversation &&
        _anchor == null &&
        _exchanges.any(
          (item) =>
              item.id == exchange.id &&
              (item.actionNotices?.any(
                    (notice) =>
                        notice.meetingChoices?.any(
                          (option) => option.id == choice.id,
                        ) ??
                        false,
                  ) ??
                  false),
        );
    bool visible() =>
        ownsSelection() &&
        route?.isCurrent == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!visible()) return;
    _watchContentSession();
    final key = '$conversation/${exchange.id}/meeting/${choice.id}';
    _start();
    try {
      final card = await ref
          .read(assistantApiProvider)
          .selectMeetingOption(
            exchange.id,
            choice.id,
            _actionKeys.of(key),
            session,
            conversationId: conversation,
          );
      if (!visible() ||
          card.operation != 'book_resource_slot' ||
          card.parameters.meetingSize != choice.groupSize ||
          card.targetId != choice.resourceId) {
        return;
      }
      _actionKeys.done(key);
      setState(() {
        final index = _exchanges.indexWhere((item) => item.id == exchange.id);
        if (index < 0) return;
        final current = _exchanges[index];
        _exchanges[index] = AssistantExchange.fromJson({
          ...current.toJson(),
          'actions': [
            for (final existing
                in current.actions ?? const <AssistantActionCard>[])
              if (existing.id != card.id) existing.toJson(),
            card.toJson(),
          ],
        });
      });
    } on Object catch (error) {
      if (visible()) {
        setState(() => _error = error);
      }
    } finally {
      if (ownsSelection()) {
        setState(() => _busy = false);
      }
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

  Future<void> _branchFrom(AssistantExchange exchange) async {
    final owner = _branchHistoryOwner;
    final conversation = _activeConversation;
    final session = _cancel;
    if (owner == null || conversation == null) return;
    bool active() =>
        mounted &&
        !session.isCancelled &&
        identical(owner, assistantBookmarkOwner(ref)) &&
        _activeConversation == conversation &&
        _exchanges.any((item) => item.id == exchange.id) &&
        !_busy &&
        !_pickingPhotos &&
        !_editingPhoto &&
        !_choosingDraftAttachment &&
        _historyOwner != null &&
        identical(
          _historyOwner,
          ref.read(authStorageProvider).current?.sessionIdentity,
        ) &&
        ref.read(networkStatusProvider);
    if (!active() || ModalRoute.isCurrentOf(context) != true) return;
    final branch = await showAssistantBranchDialog(
      context,
      owner: owner,
      sourceSession: session,
      create: (title, cancel) async {
        if (!active() || cancel.isCancelled) return null;
        final intent = jsonEncode([conversation, exchange.id, title]);
        final result = await ref
            .read(assistantConversationApiProvider)
            .branch(
              conversationId: conversation,
              turnId: exchange.id,
              title: title,
              key: _branchKeys.of(intent),
              cancel: cancel,
            );
        if (!active() || cancel.isCancelled) return null;
        if (result.isDefault ||
            result.id.isEmpty ||
            result.id == conversation) {
          throw StateError('Expected a new private conversation');
        }
        _branchKeys.done(intent);
        return result.id;
      },
    );
    if (!mounted ||
        !active() ||
        branch == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    await context.push<void>(AppRoutes.assistantFor(branch));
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
        _choosingDraftAttachment ||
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
      _document = null;
      _quote = null;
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
    final status = ref.read(authStatusProvider).asData?.value;
    final owner = _shareOwner(status);
    if (owner == null || !identical(owner, shared.owner)) return;
    if (add && _clearForeignDraft(status)) return;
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
    _bindDraftSession(owner);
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

  void _bindDraftSession(Object owner) {
    _draftSessionOwner = owner;
    _watchContentSession();
  }

  bool _ownsDraftSession(Object? owner) =>
      owner == null ||
      identical(owner, _shareOwner(ref.read(authStatusProvider).asData?.value));

  void _watchContentSession() {
    _draftAuthWatcher ??= ref.listenManual(authStatusProvider, (_, next) {
      _clearForeignDraft(next.asData?.value);
    });
  }

  bool _clearForeignDraft(AuthenticationStatus? status) {
    final owner = _shareOwner(status);
    final draft = _draftSessionOwner;
    final history = _historyOwner;
    if ((draft == null || identical(draft, owner)) &&
        (history == null || identical(history, owner))) {
      return false;
    }
    _draftSessionOwner = null;
    _historyOwner = null;
    _sharedDocumentPreviewCancel?.cancel();
    _sharedDocumentPreviewCancel = null;
    _branchHistoryOwner = null;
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
    final privateDraftRoute = _privateDraftRoute;
    _privateDraftRoute = null;
    final session = _cancel;
    _composer.clear();
    if (mounted) {
      setState(() {
        _prompt = null;
        _selectedContext = null;
        _document = null;
        _quote = null;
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
        _choosingDraftAttachment = false;
        _editingPhoto = false;
        _uploadingPhotos = false;
        _error = null;
        _photoError = null;
        _limit = null;
        _photoLimit = 0;
        _speech.stop();
      });
      if (privateDraftRoute != null ||
          (target != null && widget.initialContext == target)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (privateDraftRoute != null && privateDraftRoute.isActive) {
            privateDraftRoute.navigator?.removeRoute(privateDraftRoute);
          }
          if (target != null &&
              mounted &&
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

  Widget _sharedDocumentReview(AssistantSharedDraft shared, bool canCompose) {
    final l = context.l10n;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CampusSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.assistantDocumentUploadDisclosure),
            Wrap(
              spacing: CampusSpace.xs,
              children: [
                FilledButton(
                  onPressed:
                      canCompose &&
                          !_choosingDraftAttachment &&
                          _document == null
                      ? () => _previewSharedDocument(shared)
                      : null,
                  child: Text(l.assistantDocumentPreview),
                ),
                TextButton(
                  onPressed: () {
                    final owner = _shareOwner(
                      ref.read(authStatusProvider).asData?.value,
                    );
                    if (ref
                        .read(assistantSharedDraftProvider.notifier)
                        .dismiss(shared, owner)) {
                      shared.document?.discard().ignore();
                    }
                  },
                  child: Text(l.assistantShareKeep),
                ),
              ],
            ),
          ],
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
    final session = _cancel;
    Future<void>? deleting;
    final selection = await showCampusDialog<AssistantConversationChoice>(
      context: context,
      builder: (_) => AssistantConversations(
        currentId: _activeConversation,
        deleteCurrent: (id, key) => deleting = ref
            .read(assistantConversationApiProvider)
            .delete(id, key, session),
      ),
    );
    if (!mounted ||
        session.isCancelled ||
        _busy ||
        _pickingPhotos ||
        _editingPhoto ||
        _choosingDraftAttachment) {
      return;
    }
    if (selection == null && deleting != null) {
      // The picker can close before DELETE completes. Serialize the refresh
      // behind it even if the response was lost after the server committed.
      _start();
      try {
        await deleting;
      } on Object {
        // Reconcile against history below.
      } finally {
        if (mounted && !session.isCancelled) setState(() => _busy = false);
      }
      if (!mounted || session.isCancelled) return;
    }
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
            _selectedContext != null ||
            _document != null ||
            _quote != null)) {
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
          _choosingDraftAttachment ||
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
    final canBranch =
        bookmarkOwner != null &&
        identical(bookmarkOwner, _branchHistoryOwner) &&
        _activeConversation != null &&
        online &&
        !_busy &&
        !_pickingPhotos &&
        !_editingPhoto &&
        !_choosingDraftAttachment &&
        _historyOwner != null &&
        identical(
          _historyOwner,
          ref.read(authStorageProvider).current?.sessionIdentity,
        );
    final shared = ref.watch(assistantSharedDraftProvider);
    final documentOwner = _shareOwner(
      ref.watch(authStatusProvider).asData?.value,
    );
    final shareOwner = shared == null ? null : documentOwner;
    final renderedSession = _cancel;
    final historyOwner = _historyOwner;
    final galleryConversation = _activeConversation ?? widget.conversationId;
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
    final hasRejectedPhoto = _photos.any((photo) => photo.rejected);
    final canSend =
        canCompose &&
        !hasRejectedPhoto &&
        !_choosingDraftAttachment &&
        (target == null || preview?.asData?.value != null);
    // A pin page starts at its anchor. Keep the local draft on the latest
    // page so even a multi-screen reply cannot displace the pinned row.
    final interrupted = _anchor == null ? _interrupted : null;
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
                  _document == null &&
                  _quote == null &&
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
              onPressed:
                  online &&
                      !_busy &&
                      !_pickingPhotos &&
                      !_editingPhoto &&
                      !_choosingDraftAttachment
                  ? _browseAttachments
                  : null,
              icon: const Icon(Icons.photo_library_outlined),
              tooltip: l10n.assistantSavedPhotos,
            ),
          IconButton(
            onPressed:
                !online ||
                    _busy ||
                    _pickingPhotos ||
                    _editingPhoto ||
                    _choosingDraftAttachment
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
                    _choosingDraftAttachment ||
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
            onPressed:
                !online ||
                    _busy ||
                    _pickingPhotos ||
                    _editingPhoto ||
                    _choosingDraftAttachment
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
                    _choosingDraftAttachment ||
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
                        branch:
                            canBranch &&
                                exchange.prompt.trim().isNotEmpty &&
                                exchange.answer.trim().isNotEmpty
                            ? IconButton(
                                tooltip: l10n.assistantBranch,
                                icon: const Icon(Icons.call_split),
                                onPressed: () => _branchFrom(exchange),
                              )
                            : null,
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
                        quote:
                            canCompose &&
                                !_choosingDraftAttachment &&
                                documentOwner != null &&
                                identical(documentOwner, historyOwner) &&
                                _activeConversation != null &&
                                exchange.answer.trim().isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.format_quote),
                                tooltip: l10n.assistantQuotePick,
                                onPressed: () => _pickQuote(exchange),
                              )
                            : null,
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
                              onMeetingChoice: canCompose
                                  ? (choice) =>
                                        _selectMeetingOption(exchange, choice)
                                  : null,
                              showMeetingChoices:
                                  !(exchange.actions?.any(
                                        (card) =>
                                            card.parameters.meetingSize != null,
                                      ) ??
                                      false),
                            ),
                          for (final card
                              in exchange.actions ??
                                  const <AssistantActionCard>[])
                            AssistantActionView(
                              key: ValueKey(card.id),
                              card: _resolvedActions[card.id] ?? card,
                              error: _actionErrors[card.id],
                              gallerySession: renderedSession,
                              onConfirm: _busy || !online
                                  ? null
                                  : () => _resolve(
                                      card,
                                      card.operation == 'draft_message'
                                          ? AssistantDecision.sendDraft
                                          : AssistantDecision.confirm,
                                      gallerySession:
                                          card.parameters.gallery == null &&
                                              card.parameters.meetingSize ==
                                                  null &&
                                              assistantPhotoDraftKind(
                                                    card.operation,
                                                  ) ==
                                                  null
                                          ? null
                                          : renderedSession,
                                      galleryOwner: historyOwner,
                                      galleryConversation: galleryConversation,
                                    ),
                              onReject: _busy || !online
                                  ? null
                                  : () => _resolve(
                                      card,
                                      AssistantDecision.reject,
                                      gallerySession:
                                          card.parameters.gallery == null &&
                                              card.parameters.meetingSize ==
                                                  null &&
                                              assistantPhotoDraftKind(
                                                    card.operation,
                                                  ) ==
                                                  null
                                          ? null
                                          : renderedSession,
                                      galleryOwner: historyOwner,
                                      galleryConversation: galleryConversation,
                                    ),
                              onSelectGallery: _busy || !online
                                  ? null
                                  : (order) => _resolve(
                                      card,
                                      AssistantDecision.confirm,
                                      galleryOrder: order,
                                      gallerySession: renderedSession,
                                      galleryOwner: historyOwner,
                                      galleryConversation: galleryConversation,
                                    ),
                              onRefresh: online && !_busy
                                  ? card.operation == 'attach_assistant_photo'
                                        ? () => _checkPhotoStatus(card)
                                        : _load
                                  : null,
                              onOpenDraft: online && !_busy
                                  ? () => _openPhotoDraft(card)
                                  : null,
                              onEdit:
                                  canCompose &&
                                      card.parameters.meetingSize == null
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
            if (_document case final draft? when !_consentRequired)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: CampusSpace.lg),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    avatar: const Icon(Icons.description_outlined),
                    label: Text(
                      draft.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: _busy
                        ? null
                        : () => _showSelectedDocument(draft),
                    onDeleted: _busy
                        ? null
                        : () => setState(() => _document = null),
                    deleteButtonTooltipMessage: l10n.assistantDocumentRemove,
                  ),
                ),
              ),
            if (_quote case final draft?
                when !_consentRequired &&
                    documentOwner != null &&
                    identical(documentOwner, _draftSessionOwner))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: CampusSpace.lg),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: InputChip(
                    avatar: const Icon(Icons.format_quote),
                    label: Text(
                      draft.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onDeleted: _busy || _choosingDraftAttachment
                        ? null
                        : () => setState(() => _quote = null),
                    deleteButtonTooltipMessage: l10n.assistantQuoteRemove,
                  ),
                ),
              ),
            if (shared != null && identical(shareOwner, shared.owner))
              if (shared.document != null)
                _sharedDocumentReview(shared, canCompose)
              else if (shared.image == null)
                _sharedTextReview(shared, canCompose)
              else
                _sharedPhotoReview(shared, canCompose, sharedPreviewAllowed),
            if (hasRejectedPhoto)
              InlineNotice(
                message: l10n.assistantPhotoRejected,
                tone: NoticeTone.error,
              )
            else if (_photoError case final message?)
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
                            if (photo.rejected)
                              Icon(
                                Icons.error_outline,
                                color: Theme.of(context).colorScheme.error,
                                size: 16,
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
                    IconButton(
                      onPressed:
                          canCompose &&
                              documentOwner != null &&
                              !_choosingDraftAttachment
                          ? _addDocument
                          : null,
                      icon: const Icon(Icons.description_outlined),
                      tooltip: l10n.assistantDocumentChoose,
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
                                      (target == null &&
                                          _document == null &&
                                          _quote == null &&
                                          _draftPhotoCount > 0))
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
    this.quote,
    this.branch,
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
  final Widget? quote;
  final Widget? branch;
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
              if (speech != null ||
                  quote != null ||
                  branch != null ||
                  (exportable && answer.trim().isNotEmpty))
                Wrap(
                  spacing: CampusSpace.sm,
                  children: [
                    ?speech,
                    ?quote,
                    ?branch,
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

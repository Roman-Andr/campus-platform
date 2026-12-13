import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/network_status.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/design_system/patterns/photos.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/photos/photo_image.dart';
import '../../../core/photos/photo_upload.dart';
import '../../../core/realtime/realtime_models.dart';
import '../../../core/router/adaptive_panes.dart';
import '../../../core/router/app_router.dart';
import '../../../core/time/city_time.dart';
import '../../../core/widgets/api_error_view.dart';
import '../../../core/widgets/saved_data_notice.dart';
import '../../complaints/presentation/complaint_form.dart';
import '../../discussion_summary/discussion_summary.dart';
import '../../listings/application/listings.dart';
import '../../privacy/application/privacy.dart';
import '../../privacy/presentation/privacy_labels.dart';
import '../../profile/application/my_profile.dart';
import '../application/chat_access.dart';
import '../application/chat_activity.dart';
import '../application/chat_config.dart';
import '../application/chat_document_draft.dart';
import '../application/chat_history.dart';
import '../application/chat_photo_draft.dart';
import '../application/chat_queue.dart';
import '../application/chat_reaction_overlay.dart';
import '../application/chat_shared_pager.dart';
import '../application/chats.dart';
import '../data/chat_api.dart';
import '../data/chat_document_transport.dart';
import '../data/chat_pins_api.dart';
import '../data/chat_reactions_api.dart';
import '../data/chat_voice_capture.dart';
import '../domain/chat.dart';
import 'attachment_strip.dart';
import 'chat_document_draft_tile.dart';
import 'chat_forward_dialog.dart';
import 'chat_labels.dart';
import 'chat_members_sheet.dart';
import 'chat_message_documents.dart';
import 'chat_pins_dialog.dart';
import 'chat_reaction_strip.dart';
import 'chat_shared_dialog.dart';
import 'chat_summary_settings.dart';
import 'chat_voice_composer.dart';
import 'chat_voice_playback_dialog.dart';
import 'conversation_composer.dart';
import 'conversation_view.dart';
import 'edit_message_dialog.dart';
import 'message_actions.dart';
import 'message_bubble.dart';
import 'message_photos.dart';
import 'quote_preview.dart';

enum _ChatPrivacyAction { block, unblock }

class _ChatDocumentSlot {
  _ChatDocumentSlot(this.chat, this.owner);

  final String chat;
  final Object owner;
  final ChatDocumentDraft draft = ChatDocumentDraft();
  String? reservedId;
}

/// A personal or group dialog: history ordered by the server, a durable composer
/// and live wakeups that reconcile the history through the API.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({required this.id, this.initialSequence, super.key});

  final String id;

  /// Message sequence of a search hit to reveal when the screen opens.
  final int? initialSequence;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _sharedContentChanges = StreamController<void>.broadcast();
  var _pinScope = CancelToken();
  Object? _pinOwner;
  bool _pinChanging = false;
  String? _pinRetryKey;
  ({ChatPin pin, bool pinned})? _pinIntent;
  String? _expectedPinId;
  ProviderSubscription<AsyncValue<ChatHistoryState>>? _historyListener;
  StreamSubscription<MessageOutput>? _delivered;
  StreamSubscription<AuthenticationStatus>? _reactionAuthEvents;
  late final ChatHistory _history;
  late final ChatQueue _queue;
  late final AppLifecycleListener _lifecycle;
  late ChatReactionOverlay _reactions;
  bool? _reactionRealtimeReady;
  ChatActivity? _activity;
  bool _activityScheduled = false;
  bool _foreground = true;
  String? _formError;
  String? _olderError;
  String? _privacyError;
  String? _actionError;
  String? _photoNotice;
  ChatQuote? _replyTo;
  final _documentSlots = <_ChatDocumentSlot>[];
  Object? _documentBatch;
  final _documentReads = <CancelToken>{};
  Object? _documentReader;
  String? _blockKey;
  String? _unblockKey;
  bool _privacyBusy = false;
  bool _prependInProgress = false;
  bool _initialScrollDone = false;
  bool _jumpLoading = false;
  bool _targetRevealed = false;
  double _targetCacheExtent = 5000;
  int _shownMessages = 0;
  int? _targetSequence;
  String? _jumpError;
  final _targetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _foreground = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    _reactions = _createReactions();
    _reactionAuthEvents = ref
        .read(authSessionProvider)
        .authenticationStatus
        .listen((_) => _syncReactions());
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        if (!_foreground) _activity?.setVisible(false);
        _syncReactions();
        _scheduleActivity();
      },
    );
    ref.listenManual(networkStatusProvider, (_, _) => _syncReactions());
    ref.listenManual(authStatusProvider, (_, next) {
      if (!mounted) return;
      _syncReactions();
      final owner = ref.read(authStorageProvider).current?.sessionIdentity;
      if (next.value != AuthenticationStatus.authenticated ||
          !identical(_pinOwner, owner)) {
        _resetPinScope();
      }
      if (next.value == AuthenticationStatus.unauthenticated ||
          (_documentReader != null && !identical(_documentReader, owner)) ||
          _documentSlots.any((slot) => !identical(slot.owner, owner))) {
        _dropDocumentScope();
        setState(() {});
      }
    });
    ref.listenManual(chatAccessProvider, (_, denied) {
      if (!mounted) return;
      _syncReactions();
      if (!denied.containsKey(widget.id)) return;
      _dropDocumentScope();
      _resetPinScope();
      setState(() {});
    });
    _scroll.addListener(_scheduleActivity);
    _input.addListener(_inputChanged);
    _historyListener = ref.listenManual(chatHistoryProvider(widget.id), (
      _,
      history,
    ) {
      if (history is AsyncData && mounted) {
        unawaited(
          _history.watchRealtime(
            ref.read(chatRealtimeProvider),
            onPresence: () => _activity?.presenceWakeup(),
            onContentChanged: () {
              if (!_sharedContentChanges.isClosed) {
                _sharedContentChanges.add(null);
              }
            },
            onStatus: (status) {
              final ready =
                  status.phase == RealtimeSubscriptionPhase.subscribed &&
                  !status.stale;
              _activity?.setRealtime(ready);
              if (ready && _reactionRealtimeReady == false) {
                _reactions.refresh();
              }
              _reactionRealtimeReady = ready;
            },
          ),
        );
      }
    });
    _history = ref.read(chatHistoryProvider(widget.id).notifier);
    _queue = ref.read(chatQueueProvider.notifier);
    _targetSequence = widget.initialSequence;
    if (_targetSequence != null) unawaited(_openSearchHit());
    _delivered = _queue.delivered.listen((message) {
      if (message.chatId == widget.id) {
        unawaited(_history.mergeDelivered(message));
      }
    });
  }

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _sharedContentChanges.add(null);
      _dropDocumentScope();
      _resetPinScope();
      _reactions.dispose();
      _reactions = _createReactions();
      _reactionRealtimeReady = null;
    }
  }

  @override
  void dispose() {
    _pinScope.cancel();
    _dropDocumentScope();
    unawaited(_reactionAuthEvents?.cancel());
    _reactions.dispose();
    _lifecycle.dispose();
    _sharedContentChanges.add(null);
    unawaited(_sharedContentChanges.close());
    _activity?.setVisible(false);
    _historyListener?.close();
    unawaited(_delivered?.cancel());
    unawaited(_history.unwatchRealtime());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Object? _reactionSession() {
    if (!mounted ||
        !_foreground ||
        !ref.read(networkStatusProvider) ||
        ref.read(authStatusProvider).value !=
            AuthenticationStatus.authenticated ||
        ref.read(chatAccessProvider).containsKey(widget.id)) {
      return null;
    }
    return ref.read(authStorageProvider).current?.sessionIdentity;
  }

  ChatReactionOverlay _createReactions() => ChatReactionOverlay(
    chatId: widget.id,
    api: ref.read(chatReactionsApiProvider),
    currentSession: _reactionSession,
  )..setSession(_reactionSession());

  void _syncReactions() {
    if (mounted) _reactions.setSession(_reactionSession());
  }

  String _lastInput = '';

  void _inputChanged() {
    final text = _input.text;
    if (text == _lastInput) return;
    _lastInput = text;
    _activity?.compositionChanged(text);
  }

  void _scheduleActivity() {
    if (_activityScheduled) return;
    _activityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _activityScheduled = false;
      if (mounted) _syncActivity();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _syncActivity() {
    final activity = _activity;
    if (activity == null) return;
    final chat = ref.read(chatProvider(widget.id)).value;
    final history = ref.read(chatHistoryProvider(widget.id));
    final active =
        _foreground &&
        ModalRoute.of(context)?.isCurrent == true &&
        chat != null &&
        history.value != null &&
        !ref.read(chatAccessProvider).containsKey(widget.id);
    activity.setVisible(active);
    if (!active ||
        history.isLoading ||
        _targetSequence != null ||
        _prependInProgress ||
        !_scroll.hasClients ||
        _scroll.position.extentAfter > 1) {
      return;
    }
    final cursor = chat.readState?.lastReadSequence;
    final user = ref.read(myProfileProvider).value;
    if (cursor == null || user == null) return;
    final through = history.value?.messages.reversed
        .where((message) => message.senderId != user.id)
        .firstOrNull;
    activity.viewed(cursor, through);
  }

  Future<void> _openSearchHit() async {
    if (_jumpLoading || !mounted) return;
    _jumpLoading = true;
    try {
      await ref.read(chatHistoryProvider(widget.id).future);
      if (!mounted) return;
      await _history.openAt(_targetSequence!);
      if (mounted) setState(() => _jumpError = null);
    } on ChatMessageContextUnavailable {
      if (mounted) {
        setState(() => _jumpError = context.l10n.chatSearchMessageUnavailable);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _jumpError = chatFailureMessage(context.l10n, error));
      }
    } finally {
      _jumpLoading = false;
    }
  }

  void _retrySearchHit() {
    _targetRevealed = false;
    _targetCacheExtent = 5000;
    setState(() => _jumpError = null);
    unawaited(_openSearchHit());
  }

  Future<void> _retryHistory() async {
    if (ref.read(chatAccessProvider).containsKey(widget.id)) {
      try {
        final chat = await ref.refresh(chatProvider(widget.id).future);
        if (chat == null) return;
      } on Object {
        return;
      }
      if (!mounted || ref.read(chatAccessProvider).containsKey(widget.id)) {
        return;
      }
    } else {
      ref.invalidate(chatHistoryProvider(widget.id));
      ref.invalidate(chatProvider(widget.id));
    }
    if (_targetSequence != null) {
      _targetRevealed = false;
      _targetCacheExtent = 5000;
      unawaited(_openSearchHit());
    }
  }

  /// The current visible snapshot of the chosen quote.
  ///
  /// The composer never keeps an old text after an edit and never shows the
  /// text of a deleted message; the wire `reply_to_id` is only sent while
  /// the message is still visible.
  ChatQuote? _resolveQuote(ChatHistoryState? history) {
    final chosen = _replyTo;
    if (chosen == null || history == null) return null;
    final message = history.messages
        .where((message) => message.id == chosen.messageId)
        .firstOrNull;
    return message == null ? null : chatQuoteOf(message);
  }

  Future<void> _openSharedContent() async {
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final chatId = widget.id;
    if (owner == null || ModalRoute.isCurrentOf(context) != true) return;
    bool current() =>
        mounted &&
        widget.id == chatId &&
        !ref.read(chatAccessProvider).containsKey(chatId) &&
        ref.read(authStatusProvider).value ==
            AuthenticationStatus.authenticated &&
        identical(
          owner,
          ref.read(authStorageProvider).current?.sessionIdentity,
        );
    if (!current()) return;
    final item = await showCampusDialog<ChatSharedItem>(
      context: context,
      builder: (_) => ChatSharedDialog(
        chatId: chatId,
        owner: owner,
        contentChanges: _sharedContentChanges.stream,
      ),
    );
    if (!mounted ||
        item == null ||
        item.chatId != chatId ||
        item.sequence <= 0 ||
        !current() ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    await context.push<void>(
      AppRoutes.chatOf(chatId, messageSequence: item.sequence),
    );
  }

  void _resetPinScope() {
    _pinScope.cancel();
    _pinScope = CancelToken();
    _pinOwner = null;
    _pinChanging = false;
    _pinRetryKey = null;
    _pinIntent = null;
    if (_expectedPinId != null) {
      _expectedPinId = null;
      _targetSequence = null;
    }
  }

  ({String chat, Object owner, CancelToken cancel})? _activePinScope() {
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    if (owner == null ||
        !_foreground ||
        ref.read(authStatusProvider).value !=
            AuthenticationStatus.authenticated ||
        ref.read(chatAccessProvider).containsKey(widget.id)) {
      return null;
    }
    if (!identical(_pinOwner, owner)) {
      _resetPinScope();
      _pinOwner = owner;
    }
    return (chat: widget.id, owner: owner, cancel: _pinScope);
  }

  bool _ownsPinScope(({String chat, Object owner, CancelToken cancel}) scope) =>
      mounted &&
      _foreground &&
      !scope.cancel.isCancelled &&
      identical(_pinScope, scope.cancel) &&
      widget.id == scope.chat &&
      ref.read(authStatusProvider).value ==
          AuthenticationStatus.authenticated &&
      identical(
        scope.owner,
        ref.read(authStorageProvider).current?.sessionIdentity,
      ) &&
      !ref.read(chatAccessProvider).containsKey(scope.chat);

  bool _observePinAccessLoss(
    Object error,
    ({String chat, Object owner, CancelToken cancel}) scope,
  ) {
    if (!_ownsPinScope(scope)) return false;
    final failure = ApiFailure.from(error);
    return failure is ProblemFailure &&
        failure.code == ProblemCode.chatNotFound &&
        _history.reportAccessDenial(error);
  }

  Future<void> _openPins() async {
    final scope = _activePinScope();
    if (scope == null || ModalRoute.isCurrentOf(context) != true) return;
    final selected = await showCampusDialog<ChatPin>(
      context: context,
      builder: (_) => ChatPinsDialog(
        chatId: scope.chat,
        owner: scope.owner,
        source: scope.cancel,
        contentChanges: _sharedContentChanges.stream,
        onAccessFailure: (error) => _observePinAccessLoss(error, scope),
      ),
    );
    if (!mounted ||
        selected == null ||
        !_ownsPinScope(scope) ||
        ModalRoute.isCurrentOf(context) != true ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    try {
      await _history.openAt(
        selected.sequence,
        expectedMessageId: selected.messageId,
        isSourceCurrent: () =>
            _ownsPinScope(scope) && ModalRoute.isCurrentOf(context) == true,
      );
      if (!mounted ||
          !_ownsPinScope(scope) ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      if (!_hasPinSource(scope.chat, selected)) {
        throw const ChatMessageContextUnavailable();
      }
      setState(() {
        _expectedPinId = selected.messageId;
        _targetSequence = selected.sequence;
        _targetRevealed = false;
        _targetCacheExtent = 5000;
        _jumpError = null;
        _actionError = null;
      });
    } on Object {
      if (mounted &&
          _ownsPinScope(scope) &&
          ModalRoute.isCurrentOf(context) == true) {
        setState(
          () => _actionError = context.l10n.chatSearchMessageUnavailable,
        );
      }
    }
  }

  bool _hasPinSource(String chat, ChatPin pin) {
    final history = ref.read(chatHistoryProvider(chat)).value;
    return history?.messages.any(
          (message) =>
              message.chatId == chat &&
              message.id == pin.messageId &&
              message.sequence == pin.sequence,
        ) ??
        false;
  }

  Future<MessageAction?> _availablePinAction(
    ({String chat, Object owner, CancelToken cancel}) scope,
    ChatPin pin,
  ) async {
    try {
      final snapshot = await ref
          .read(chatPinsApiProvider)
          .list(scope.chat, scope.owner, scope.cancel);
      if (!_ownsPinScope(scope) || !snapshot.canManage) return null;
      return snapshot.items.contains(pin)
          ? MessageAction.unpin
          : MessageAction.pin;
    } on Object catch (error) {
      _observePinAccessLoss(error, scope);
      return null;
    }
  }

  Future<void> _changePin(
    ({String chat, Object owner, CancelToken cancel}) scope,
    ChatPin pin,
    bool pinned,
  ) async {
    if (!_ownsPinScope(scope) ||
        _pinChanging ||
        ModalRoute.isCurrentOf(context) != true ||
        !ref.read(networkStatusProvider)) {
      return;
    }
    _pinChanging = true;
    final intent = (pin: pin, pinned: pinned);
    if (_pinIntent != intent) {
      _pinIntent = intent;
      _pinRetryKey = const Uuid().v7();
    }
    try {
      await ref
          .read(chatPinsApiProvider)
          .setPinned(
            scope.chat,
            pin,
            pinned,
            _pinRetryKey!,
            scope.owner,
            scope.cancel,
          );
      if (!_ownsPinScope(scope)) return;
      _pinIntent = null;
      _pinRetryKey = null;
      _sharedContentChanges.add(null);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        setState(() => _actionError = null);
      }
    } on Object catch (error) {
      if (!_ownsPinScope(scope) || _observePinAccessLoss(error, scope)) return;
      final response = error is DioException ? error.response : null;
      final data = response?.data;
      final limit =
          response?.statusCode == 409 &&
          data is Map &&
          data['code'] == 'chat_pin_limit';
      if (limit || response?.statusCode == 403 || response?.statusCode == 404) {
        _pinIntent = null;
        _pinRetryKey = null;
      }
      _sharedContentChanges.add(null);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        setState(() {
          _actionError = limit
              ? context.l10n.chatPinLimit
              : response?.statusCode == 404
              ? context.l10n.chatSearchMessageUnavailable
              : context.l10n.chatPinsUnavailable;
        });
      }
    } finally {
      if (mounted && identical(_pinScope, scope.cancel)) _pinChanging = false;
    }
  }

  bool _documentScopeIsCurrent(String chat, Object owner) =>
      mounted &&
      widget.id == chat &&
      identical(
        ref.read(authStorageProvider).current?.sessionIdentity,
        owner,
      ) &&
      !ref.read(chatAccessProvider).containsKey(chat);

  void _dropDocumentScope() {
    _documentBatch = null;
    for (final request in _documentReads) {
      request.cancel();
    }
    _documentReads.clear();
    _documentReader = null;
    for (final slot in _documentSlots) {
      slot.draft.dispose();
    }
    // An in-flight enqueue can already own a receipt. Never delete from
    // cleanup; unused reservations expire on the server.
    _documentSlots.clear();
  }

  bool _allDocumentSlotsBelongTo(String chat, Object? owner) => _documentSlots
      .every((slot) => slot.chat == chat && identical(slot.owner, owner));

  Future<void> _pickDocument() async {
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final chat = widget.id;
    final l = context.l10n;
    if (!_allDocumentSlotsBelongTo(chat, owner)) {
      _dropDocumentScope();
      setState(() {});
      return;
    }
    if (owner == null ||
        !_documentScopeIsCurrent(chat, owner) ||
        _documentBatch != null ||
        _documentSlots.length >= chatDocumentMaxCount ||
        _documentSlots.any((slot) => slot.draft.picking)) {
      return;
    }
    final slot = _ChatDocumentSlot(chat, owner);
    setState(() => _documentSlots.add(slot));
    await slot.draft.pick(
      picker: ref.read(chatDocumentPickerProvider),
      types: chatDocumentPickerTypes(l.chatDocumentChoose),
      mimeByExtension: chatDocumentMediaTypes,
      maxBytes: chatDocumentMaxBytes,
    );
    if (!_documentScopeIsCurrent(chat, owner) ||
        !_documentSlots.contains(slot)) {
      return;
    }
    if (slot.draft.file == null) {
      final problem = slot.draft.problem;
      _removeDocument(slot);
      if (problem != null) {
        setState(() => _formError = _documentProblem(l, problem));
      }
    } else {
      setState(() {});
    }
  }

  String _documentProblem(AppLocalizations l, ChatDocumentProblem problem) =>
      switch (problem) {
        ChatDocumentProblem.tooLarge => l.chatDocumentTooLarge,
        ChatDocumentProblem.unsupported => l.chatDocumentUnsupported,
        ChatDocumentProblem.unreadable ||
        ChatDocumentProblem.upload => l.chatDocumentFailed,
      };

  void _removeDocument(_ChatDocumentSlot slot) {
    if (_documentBatch != null || !_documentSlots.contains(slot)) return;
    if (!_documentScopeIsCurrent(slot.chat, slot.owner)) return;
    final id = slot.reservedId;
    setState(() {
      _documentSlots.remove(slot);
      _formError = null;
    });
    slot.draft.dispose();
    if (id != null) {
      ref
          .read(chatDocumentTransportProvider)
          .discard(slot.chat, id, slot.owner, CancelToken())
          .ignore();
    }
  }

  Future<void> _saveChatDocument(
    String message,
    ChatDocumentOutput document,
  ) async {
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final chat = widget.id;
    if (owner == null || !_documentScopeIsCurrent(chat, owner)) return;
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true || _documentReads.isNotEmpty) return;
    bool visible() =>
        _documentScopeIsCurrent(chat, owner) &&
        route?.isCurrent == true &&
        (ref
                .read(chatHistoryProvider(chat))
                .value
                ?.messages
                .any(
                  (row) =>
                      row.id == message &&
                      (row.documents?.any((item) => item.id == document.id) ??
                          false),
                ) ??
            false);
    if (!visible()) return;
    final request = CancelToken();
    final transport = ref.read(chatDocumentTransportProvider);
    final save = ref.read(chatDocumentSaverProvider);
    _documentReads.add(request);
    _documentReader = owner;
    try {
      final bytes = await transport.download(
        chat,
        message,
        document.id,
        owner,
        request,
        size: document.sizeBytes,
        mediaType: chatDocumentMediaType(document),
      );
      if (!visible() || request.isCancelled) return;
      await save(document.name, chatDocumentMediaType(document), bytes);
    } on Object {
      if (visible() && !request.isCancelled) {
        setState(() => _formError = context.l10n.chatDocumentSaveFailed);
      }
    } finally {
      _documentReads.remove(request);
      if (_documentReads.isEmpty) _documentReader = null;
    }
  }

  Future<void> _openVoice(ChatThreadItem item) async {
    final chat = widget.id;
    final message = item.id;
    final voice = item.voice;
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final leaf = ModalRoute.of(context);
    final root = Navigator.of(context, rootNavigator: true);
    if (owner == null ||
        message == null ||
        voice == null ||
        leaf?.isCurrent != true ||
        !_documentScopeIsCurrent(chat, owner) ||
        !_foreground) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => ChatVoicePlaybackDialog(
        owner: owner,
        source: (
          chatId: chat,
          messageId: message,
          voiceId: voice.id,
          frameCount: voice.frameCount,
        ),
        isChatCurrent: () =>
            _documentScopeIsCurrent(chat, owner) &&
            _foreground &&
            // The dialog owns the current root route. Its chat can be the
            // still-active route directly beneath it on that same navigator.
            (identical(leaf?.navigator, root)
                ? leaf?.isActive == true
                : leaf?.isCurrent == true),
      ),
    );
  }

  Future<void> _composeVoice() async {
    final chat = widget.id;
    final leaf = ModalRoute.of(context);
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final me = ref.read(myProfileProvider).value;
    if (owner == null ||
        me == null ||
        !_documentScopeIsCurrent(chat, owner) ||
        !_foreground ||
        leaf?.isCurrent != true) {
      return;
    }
    final message = await showDialog<MessageOutput>(
      context: context,
      builder: (_) =>
          ChatVoiceComposer(chat: chat, owner: owner, sender: me.id),
    );
    if (message == null ||
        !_foreground ||
        leaf?.isCurrent != true ||
        !_documentScopeIsCurrent(chat, owner)) {
      return;
    }
    await ref.read(chatHistoryProvider(chat).notifier).mergeDelivered(message);
  }

  Future<void> _send() async {
    final session = ref.read(authStorageProvider).current?.sessionIdentity;
    if (!_allDocumentSlotsBelongTo(widget.id, session)) {
      _dropDocumentScope();
      setState(() {});
      return; // Never fall through to a text-only send after a scope change.
    }
    if (_documentBatch != null ||
        _documentSlots.any((slot) => slot.draft.picking)) {
      return;
    }
    final l10n = context.l10n;
    final text = _input.text;
    if (text.runes.length > ref.read(chatConfigProvider).maxMessageLength) {
      setState(
        () => _formError = l10n.chatMessageTooLong(
          ref.read(chatConfigProvider).maxMessageLength,
        ),
      );
      return;
    }
    final draft = ref.read(chatPhotoDraftProvider(widget.id).notifier);
    if (draft.busy) {
      setState(() => _formError = l10n.chatPhotoWait);
      return;
    }
    if (draft.failed) {
      setState(() => _formError = l10n.chatPhotoFix);
      return;
    }
    final photoIds = draft.readyIds;
    final replyTo = _resolveQuote(
      ref.read(chatHistoryProvider(widget.id)).value,
    );
    if (_replyTo != null && replyTo == null) {
      setState(() {
        _replyTo = null;
        _formError = l10n.chatQuoteDeleted;
      });
      return;
    }
    final slots = List<_ChatDocumentSlot>.of(_documentSlots);
    final batch = slots.isEmpty ? null : Object();
    final chat = widget.id;
    final owner = slots.firstOrNull?.owner;
    bool current() =>
        mounted &&
        widget.id == chat &&
        (batch == null ||
            (identical(batch, _documentBatch) &&
                owner != null &&
                _documentScopeIsCurrent(chat, owner)));
    final documents = <String>[];
    if (batch != null) setState(() => _documentBatch = batch);
    try {
      if (owner != null) {
        final transport = ref.read(chatDocumentTransportProvider);
        for (final slot in slots) {
          if (!current() ||
              slot.chat != chat ||
              !identical(slot.owner, owner)) {
            return;
          }
          final id = await slot.draft.upload((file, cancel, progress) async {
            final id = await transport.upload(
              slot.chat,
              slot.owner,
              file,
              cancel,
              progress,
              onReserved: (id) {
                if (current() && _documentSlots.contains(slot)) {
                  slot.reservedId = id;
                }
              },
            );
            if (!current()) throw const ChatQueueUnauthorized();
            return id;
          });
          if (!current() || id == null) return;
          documents.add(id);
        }
        if (_input.text != text ||
            _replyTo?.messageId != replyTo?.messageId ||
            _resolveQuote(ref.read(chatHistoryProvider(chat)).value)
                    ?.messageId !=
                replyTo?.messageId ||
            draft.busy ||
            draft.failed ||
            !listEquals(draft.readyIds, photoIds)) {
          return; // Require Send again on the edited draft.
        }
      }
      await _queue.send(
        chat,
        text,
        replyTo: replyTo,
        photoIds: photoIds,
        documentIds: documents,
        expectedSession: owner,
      );
      if (!current()) return;
      for (final slot in slots) {
        _documentSlots.remove(slot);
        slot.draft.dispose(); // Ownership has moved to the outbox.
      }
      if (listEquals(draft.readyIds, photoIds)) draft.clear();
      if (_input.text == text) _input.clear();
      setState(() {
        _formError = null;
        if (_replyTo?.messageId == replyTo?.messageId) _replyTo = null;
      });
      _scrollToEnd();
    } on ChatMessageEmpty {
      if (current()) setState(() => _formError = l10n.chatMessageEmpty);
    } on ChatMessageTooLong catch (error) {
      if (current()) {
        setState(() => _formError = l10n.chatMessageTooLong(error.maxLength));
      }
    } on Object catch (error) {
      if (!current()) return;
      setState(() => _formError = chatFailureMessage(l10n, error));
    } finally {
      if (mounted && batch != null && identical(_documentBatch, batch)) {
        if (!_documentScopeIsCurrent(chat, owner!)) {
          _dropDocumentScope();
        }
        setState(() => _documentBatch = null);
      }
    }
  }

  Future<void> _attachPhotos(bool camera) async {
    final l10n = context.l10n;
    final draft = ref.read(chatPhotoDraftProvider(widget.id).notifier);
    final picker = ref.read(photoPickerProvider);
    final config = ref.read(photoConfigProvider);
    final files = camera
        ? [?await picker.camera()]
        : await picker.gallery(limit: draft.room);
    if (files.isEmpty || !mounted) return;
    final result = await draft.add(files);
    if (!mounted) return;
    setState(() {
      _photoNotice = [
        if (result.overLimit > 0) l10n.photoLimit(draft.limit),
        for (final name in result.tooLarge)
          l10n.photoTooLarge(name, (config.maxBytes / (1024 * 1024)).ceil()),
      ].join('\n');
    });
  }

  Future<void> _showMessageActions(ChatThreadItem item, bool blocked) async {
    if (item.isPending ||
        item.id == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final me = ref.read(myProfileProvider).value;
    final mine = item.senderId == me?.id;
    final scope = _activePinScope();
    final sequence = item.sequence;
    final pin = sequence == null
        ? null
        : (messageId: item.id!, sequence: sequence);
    Future<MessageAction?>? pinAction;
    if (!blocked &&
        scope != null &&
        pin != null &&
        !_pinChanging &&
        ref.read(networkStatusProvider)) {
      pinAction = _availablePinAction(scope, pin);
    }
    final owner = _reactionSession();
    final chat = widget.id;
    final forwardOwner = ref.read(authStorageProvider).current?.sessionIdentity;
    final source = _forwardSource(chat, item.id!);
    final route = ModalRoute.of(context);
    final action = await showMessageActions(context, [
      if (!blocked && item.voice == null) MessageAction.reply,
      if (!blocked && owner != null) MessageAction.react,
      if (mine && item.voice == null) MessageAction.edit,
      if (mine) MessageAction.delete,
      if (me != null && !mine) MessageAction.report,
      if (forwardOwner != null && me != null && source != null)
        MessageAction.forward,
    ], pinAction: pinAction);
    if (!mounted || action == null) return;
    switch (action) {
      case MessageAction.reply:
        setState(() {
          _replyTo = ChatQuote(
            messageId: item.id!,
            senderId: item.senderId,
            text: item.text,
            createdAt: item.createdAt,
          );
          _actionError = null;
        });
      case MessageAction.react:
        if (owner == null || !_canReact(chat, item.id!, owner)) return;
        _reactions.refresh();
        final choice = await pickChatReaction(context);
        if (choice == null || !_canReact(chat, item.id!, owner)) return;
        await _chooseReaction(
          chat,
          item.id!,
          owner,
          _reactions.summary(item.id!)?.own == choice ? null : choice,
        );
      case MessageAction.edit:
        await _editMessage(item);
      case MessageAction.delete:
        await _deleteMessage(item);
      case MessageAction.report:
        await _reportMessage(item.id!);
      case MessageAction.forward:
        if (forwardOwner != null &&
            me != null &&
            source != null &&
            (route?.isCurrent ?? true)) {
          await _forwardMessage(source, forwardOwner, me.id);
        }
      case MessageAction.pin:
      case MessageAction.unpin:
        if (scope != null && pin != null) {
          await _changePin(scope, pin, action == MessageAction.pin);
        }
    }
  }

  MessageOutput? _forwardSource(String chat, String id) {
    final message = ref
        .read(chatHistoryProvider(chat))
        .value
        ?.messages
        .where((value) => value.chatId == chat && value.id == id)
        .firstOrNull;
    if (message == null ||
        message.sequence <= 0 ||
        chatVoiceOf(message) != null ||
        message.text.trim().isEmpty ||
        message.replyToId != null ||
        message.replyTo != null ||
        (message.photoIds?.isNotEmpty ?? false) ||
        (message.documents?.isNotEmpty ?? false)) {
      return null;
    }
    return message;
  }

  Future<void> _forwardMessage(
    MessageOutput source,
    Object owner,
    String myId,
  ) async {
    final chat = source.chatId;
    final route = ModalRoute.of(context);
    bool currentSource() {
      if (!mounted ||
          !_foreground ||
          widget.id != chat ||
          !(route?.isActive ?? true) ||
          ref.read(myProfileProvider).value?.id != myId ||
          !identical(
            owner,
            ref.read(authStorageProvider).current?.sessionIdentity,
          ) ||
          ref.read(chatAccessProvider).containsKey(chat)) {
        return false;
      }
      final current = _forwardSource(chat, source.id);
      return current != null &&
          current.sequence == source.sequence &&
          current.version == source.version &&
          current.text == source.text;
    }

    if (!currentSource()) return;
    final changes = StreamController<void>.broadcast();
    final history = ref.listenManual(chatHistoryProvider(chat), (_, _) {
      if (!changes.isClosed) changes.add(null);
    });
    final realtime = _sharedContentChanges.stream.listen((_) {
      if (!changes.isClosed) changes.add(null);
    });
    try {
      final delivered = await showChatForwardDialog(
        context,
        source: (chatId: chat, messageId: source.id),
        currentUserId: myId,
        owner: owner,
        sourceIsCurrent: currentSource,
        sourceChanges: changes.stream,
      );
      if (delivered == true &&
          mounted &&
          _foreground &&
          widget.id == chat &&
          (route?.isCurrent ?? true) &&
          identical(
            owner,
            ref.read(authStorageProvider).current?.sessionIdentity,
          )) {
        ref.invalidate(chatDialogsProvider);
      }
    } finally {
      history.close();
      await realtime.cancel();
      await changes.close();
    }
  }

  bool _canReact(String chat, String id, Object owner) =>
      mounted &&
      widget.id == chat &&
      identical(_reactionSession(), owner) &&
      (ref
              .read(chatHistoryProvider(chat))
              .value
              ?.messages
              .any((message) => message.id == id && message.chatId == chat) ??
          false);

  Future<void> _chooseReaction(
    String chat,
    String id,
    Object owner,
    ChatReactionChoice? choice,
  ) async {
    if (!_canReact(chat, id, owner) || _reactions.busy(id)) return;
    final saved = await _reactions.choose(id, choice);
    if (!_canReact(chat, id, owner)) return;
    setState(
      () => _actionError = saved ? null : context.l10n.chatReactionFailed,
    );
  }

  Future<void> _reportMessage(String id) async {
    final me = ref.read(myProfileProvider).value;
    final history = ref.read(chatHistoryProvider(widget.id)).value;
    if (me == null || history == null) return;
    final messages = history.messages;
    final target = messages.where((message) => message.id == id).firstOrNull;
    if (target == null) return;
    final l10n = context.l10n;
    final timezone = me.cityTimezone ?? 'UTC';
    ComplaintMessagePreview preview(MessageOutput message) => (
      id: message.id,
      text: message.text,
      sentAt: formatCityTime(
        message.createdAt,
        timezone: timezone,
        city: timezone,
        l10n: l10n,
        includeDate: true,
      ),
      photoCount: message.photoIds?.length ?? 0,
    );
    await openComplaintForm(
      context,
      type: ComplaintTargetType.message,
      id: id,
      message: preview(target),
      otherMessages: [
        for (final message in messages.reversed)
          if (message.id != id) preview(message),
      ],
    );
  }

  bool _isGone(Object error) {
    final failure = ApiFailure.from(error);
    return failure is ProblemFailure &&
        (failure.status == 404 ||
            failure.code == ProblemCode.chatMessageDeleted);
  }

  Future<void> _editMessage(ChatThreadItem item) async {
    final l10n = context.l10n;
    final result = await showCampusDialog<EditOutcome>(
      context: context,
      builder: (_) =>
          EditMessageDialog(chatId: widget.id, item: item, history: _history),
    );
    if (!mounted) return;
    switch (result) {
      case EditOutcome.saved:
        _sharedContentChanges.add(null);
        setState(() => _actionError = null);
      case EditOutcome.gone:
        _sharedContentChanges.add(null);
        if (_replyTo?.messageId == item.id) {
          setState(() => _replyTo = null);
        }
        setState(() => _actionError = l10n.chatMessageDeleted);
      case null:
        break;
    }
  }

  Future<void> _deleteMessage(ChatThreadItem item) async {
    final l10n = context.l10n;
    final key = const Uuid().v7();
    var error = l10n.chatDeleteFailed;
    var failed = false;
    final deleted = await showCampusDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          scrollable: true,
          title: Text(l10n.chatDeleteTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.chatDeleteExplanation),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(top: CampusSpace.sm),
                  child: Text(
                    error,
                    key: const Key('chat-delete-error'),
                    style: TextStyle(
                      color: Theme.of(dialogContext).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              key: const Key('chat-delete-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.chatCancel),
            ),
            FilledButton(
              key: const Key('chat-delete-confirm'),
              onPressed: () async {
                try {
                  await ref
                      .read(chatApiProvider)
                      .deleteMessage(widget.id, item.id!, idempotencyKey: key);
                  if (!mounted) return;
                  await _history.removeMessage(
                    item.id!,
                    sequence: item.sequence,
                    version: item.version,
                  );
                  if (!mounted) return;
                  _sharedContentChanges.add(null);
                  if (_replyTo?.messageId == item.id) {
                    setState(() => _replyTo = null);
                  }
                  if (!dialogContext.mounted) return;
                  Navigator.of(dialogContext).pop(true);
                } on Object catch (failure) {
                  if (!mounted) return;
                  if (_history.reportAccessDenial(failure)) {
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop(false);
                    }
                    return;
                  }
                  if (_isGone(failure)) {
                    await _history.removeMessage(
                      item.id!,
                      sequence: item.sequence,
                      version: item.version,
                    );
                    if (!mounted) return;
                    _sharedContentChanges.add(null);
                    if (_replyTo?.messageId == item.id) {
                      setState(() => _replyTo = null);
                    }
                    if (!dialogContext.mounted) return;
                    Navigator.of(dialogContext).pop(false);
                    return;
                  }
                  if (!dialogContext.mounted) return;
                  setDialogState(() {
                    failed = true;
                    error = chatFailureMessage(l10n, failure);
                  });
                }
              },
              child: Text(l10n.chatDelete),
            ),
          ],
        ),
      ),
    );
    if (deleted == true && mounted) setState(() => _actionError = null);
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
      if (mounted) _syncActivity();
    });
  }

  bool get _isNearBottom =>
      !_scroll.hasClients ||
      _scroll.position.maxScrollExtent - _scroll.position.pixels <= 80;

  Future<void> _loadOlder() async {
    if (_prependInProgress || !_scroll.hasClients) return;
    final oldMax = _scroll.position.maxScrollExtent;
    final oldPixels = _scroll.position.pixels;
    _prependInProgress = true;
    try {
      await _history.loadOlder();
      if (!mounted) return;
      // The error belongs to the button at the top of the list, not to the
      // composer at the bottom; a successful page clears it.
      setState(() => _olderError = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) {
          _prependInProgress = false;
          return;
        }
        final added = _scroll.position.maxScrollExtent - oldMax;
        if (added > 0) {
          _scroll.jumpTo(
            (oldPixels + added).clamp(0.0, _scroll.position.maxScrollExtent),
          );
        }
        _prependInProgress = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _olderError = chatFailureMessage(context.l10n, error);
        _prependInProgress = false;
      });
    }
  }

  Future<bool> _confirmBlock() async {
    final l10n = context.l10n;
    return await showCampusDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(l10n.chatBlockTitle),
            content: Text(l10n.chatBlockExplanation),
            actions: [
              TextButton(
                key: const Key('chat-block-cancel'),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.chatBlockCancel),
              ),
              FilledButton(
                key: const Key('chat-block-confirm'),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.chatBlock),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _block(ParticipantOutput other) async {
    if (_privacyBusy || !await _confirmBlock()) return;
    final key = _blockKey ??= const Uuid().v7();
    setState(() {
      _privacyBusy = true;
      _privacyError = null;
    });
    try {
      await ref
          .read(blockedUsersProvider.notifier)
          .block(other.id, idempotencyKey: key);
      if (!mounted) return;
      _blockKey = null;
      refreshListings(ref);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.chatBlocked)));
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _privacyError = privacyFailureMessage(context.l10n, error),
      );
    } finally {
      if (mounted) setState(() => _privacyBusy = false);
    }
  }

  Future<void> _unblock(ParticipantOutput other) async {
    if (_privacyBusy) return;
    final key = _unblockKey ??= const Uuid().v7();
    setState(() {
      _privacyBusy = true;
      _privacyError = null;
    });
    try {
      await ref
          .read(blockedUsersProvider.notifier)
          .unblock(other.id, idempotencyKey: key);
      if (!mounted) return;
      _unblockKey = null;
      refreshListings(ref);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.chatUnblocked)));
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _privacyError = privacyFailureMessage(context.l10n, error),
      );
    } finally {
      if (mounted) setState(() => _privacyBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ModalRoute.isCurrentOf(context);
    ref.watch(chatReadWakeupsProvider);
    final activity = ref.watch(chatActivityProvider(widget.id));
    _activity = activity;
    _scheduleActivity();
    final user = ref.watch(myProfileProvider).value;
    final details = ref.watch(chatProvider(widget.id));
    final denied = ref.watch(
      chatAccessProvider.select((denials) => denials.containsKey(widget.id)),
    );
    final chat = denied ? null : details.value;
    final group = chat != null && isGroupChat(chat);
    final summaryEnabled = group && chat.summaryEnabled;
    final summaryChanged = group && chat.summaryChangedAt != null;
    final canSetSummary = group && user != null && chat.organizerId == user.id;
    final history = ref.watch(chatHistoryProvider(widget.id));
    final queue = ref.watch(chatQueueProvider).value ?? const ChatQueueState();
    final other = chat == null ? null : otherParticipant(chat, user?.id);
    final personal = chat?.kind == 'personal';
    final title = group
        ? chatDisplayName(l10n, chat, user?.id)
        : other == null || participantName(other).isEmpty
        ? l10n.chatTitle
        : participantName(other);
    final blockedUsers = ref.watch(blockedUsersProvider).value;
    final knownBlocked =
        personal &&
        other != null &&
        (blockedUsers?.contains(other.id) ?? false);
    // The first loaded page may not contain the participant. Walk the
    // remaining pages before showing the composer as available; a block
    // made on another device must not be mistaken for an unblocked user.
    final checkOther =
        personal &&
        other != null &&
        !knownBlocked &&
        blockedUsers?.nextPage != null;
    final foundBlocked = other != null && checkOther
        ? ref.watch(blockedUserProvider(other.id)).value ?? false
        : false;
    final blocked = knownBlocked || foundBlocked;

    final listingId = chat?.listingId;
    final listingTitle = chat?.listingTitle?.trim();
    final hasListingCard =
        listingId != null && listingTitle != null && listingTitle.isNotEmpty;
    // The Scaffold body gets the resized bounds with its bottom inset removed.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    void openListing() =>
        context.push('/listings/${Uri.encodeComponent(listingId!)}');

    final listingCard = hasListingCard
        ? ConversationContextCard(
            title: listingTitle,
            subtitle: l10n.chatListingContext,
            onOpen: openListing,
            group: group,
            icon: chatContextIcon(chat?.kind),
          )
        : null;

    return Scaffold(
      appBar: ConversationHeader(
        leading: paneBackButton(context, AppRoutes.chats),
        title: title,
        height:
            MediaQuery.textScalerOf(context).scale(CampusGeometry.target) +
            CampusSpace.md,
        group: group,
        subtitle: group
            ? switch (chat.kind) {
                _ when summaryEnabled => l10n.chatSummaryAvailable,
                'event' => l10n.chatEventGroup,
                'ride' => l10n.chatRideGroup,
                _ => l10n.chatPurchaseGroup,
              }
            : null,
        onOpenContext:
            (group && listingId != null) || (hasListingCard && keyboardOpen)
            ? openListing
            : null,
        onMembers: !group
            ? null
            : () => showCampusSheet<void>(
                context: context,
                builder: (_) => ChatMembersSheet(chatId: widget.id),
              ),
        onSharedContent: chat == null || history.value == null || denied
            ? null
            : () => unawaited(_openSharedContent()),
        onNotifications: chat == null || history.value == null
            ? null
            : () =>
                  context.push(AppRoutes.chatNotificationSettingsOf(widget.id)),
        onPins: chat == null || history.value == null || denied
            ? null
            : () => unawaited(_openPins()),
        summarySettings: canSetSummary
            ? ChatSummarySettingsButton(chat: chat)
            : null,
        privacyAction: personal && other != null && other.id != user?.id
            ? PopupMenuButton<_ChatPrivacyAction>(
                key: const Key('chat-menu'),
                tooltip: l10n.moreActions,
                enabled: !_privacyBusy,
                onSelected: (action) => unawaited(
                  action == _ChatPrivacyAction.block
                      ? _block(other)
                      : _unblock(other),
                ),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    key: ValueKey(blocked ? 'chat-unblock' : 'chat-block'),
                    value: blocked
                        ? _ChatPrivacyAction.unblock
                        : _ChatPrivacyAction.block,
                    child: Text(blocked ? l10n.chatUnblock : l10n.chatBlock),
                  ),
                ],
              )
            : null,
      ),
      body: denied
          ? ApiErrorView(
              error: const ChatAccessLost(),
              message: chatFailureMessage,
              onRetry: _retryHistory,
            )
          : switch ((details, history)) {
              (AsyncValue(hasValue: false, :final error?), _) => ApiErrorView(
                error: error,
                message: chatFailureMessage,
                onRetry: _retryHistory,
              ),
              (AsyncValue(hasValue: true, value: null), _) => ApiErrorView(
                error: const ChatAccessLost(),
                message: chatFailureMessage,
                onRetry: _retryHistory,
              ),
              (
                AsyncValue(value: ChatOutput()),
                AsyncValue(value: final state?),
              ) =>
                _buildChat(
                  context,
                  user: user,
                  other: other,
                  groupParticipants: group ? chat.participants : null,
                  history: state,
                  queue: queue,
                  blocked: blocked,
                  activity: activity,
                  lastReadSequence: user == null
                      ? null
                      : chat?.readState?.lastReadSequence,
                  peerReadThrough: blocked ? null : chat?.peerReadThrough,
                  contextCard: keyboardOpen
                      ? null
                      : !summaryChanged && !summaryEnabled
                      ? listingCard
                      : SingleChildScrollView(
                          child: Column(
                            children: [
                              ?listingCard,
                              if (summaryChanged)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: CampusSpace.md,
                                  ),
                                  child: Text(
                                    summaryEnabled
                                        ? l10n.chatSummaryEnabledEvent
                                        : l10n.chatSummaryDisabledEvent,
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              if (summaryEnabled)
                                DiscussionSummaryButton(
                                  key: ValueKey(widget.id),
                                  objectId: widget.id,
                                  source: SummarySource.groupChat,
                                ),
                            ],
                          ),
                        ),
                ),
              (_, AsyncValue(:final error?)) => ApiErrorView(
                error: error,
                message: chatFailureMessage,
                onRetry: _retryHistory,
              ),
              _ => const Center(
                key: Key('chat-loading'),
                child: CircularProgressIndicator(),
              ),
            },
    );
  }

  Widget _buildChat(
    BuildContext context, {
    required UserOutput? user,
    required ParticipantOutput? other,
    required List<ParticipantOutput>? groupParticipants,
    required ChatHistoryState history,
    required ChatQueueState queue,
    required bool blocked,
    required ChatActivity activity,
    required int? lastReadSequence,
    required int? peerReadThrough,
    required Widget? contextCard,
  }) {
    final l10n = context.l10n;
    final groupNames = groupParticipants == null
        ? null
        : {
            for (final participant in groupParticipants)
              participant.id: participantName(participant),
          };
    final photoDraft = ref.watch(chatPhotoDraftProvider(widget.id));
    final owner = ref.read(authStorageProvider).current?.sessionIdentity;
    final ownSlots = _allDocumentSlotsBelongTo(widget.id, owner)
        ? _documentSlots
        : const <_ChatDocumentSlot>[];
    final items = chatThread(
      delivered: history.messages,
      outgoing: queue.forChat(widget.id),
      myId: user?.id ?? '',
    );
    if (_targetSequence case final sequence?
        when !_targetRevealed &&
            (_expectedPinId != null ||
                items.any((item) => item.sequence == sequence))) {
      _targetRevealed = true;
      final expected = _expectedPinId;
      final owner = _pinOwner;
      final scope = expected == null || owner == null
          ? null
          : (chat: widget.id, owner: owner, cancel: _pinScope);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            _targetSequence != sequence ||
            _expectedPinId != expected) {
          return;
        }
        if (expected != null &&
            (scope == null ||
                !_ownsPinScope(scope) ||
                ModalRoute.isCurrentOf(context) != true ||
                !_hasPinSource(scope.chat, (
                  messageId: expected,
                  sequence: sequence,
                )))) {
          setState(() {
            _targetSequence = null;
            _expectedPinId = null;
            _actionError = context.l10n.chatSearchMessageUnavailable;
          });
          return;
        }
        final target = _targetKey.currentContext;
        if (target == null) {
          // The search window is bounded, but unusually tall messages can
          // put its target beyond the normal cache. Extend it for the jump.
          setState(() {
            _targetRevealed = false;
            _targetCacheExtent *= 2;
          });
          return;
        }
        await Scrollable.ensureVisible(
          target,
          alignment: 0.45,
          duration: CampusMotion.duration(context, CampusMotion.transition),
          curve: CampusMotion.curve,
        );
        if (mounted) setState(() => _targetCacheExtent = 0);
      });
    }
    if (items.length != _shownMessages) {
      final grew = items.length > _shownMessages;
      final nearBottom = _isNearBottom;
      _shownMessages = items.length;
      if (!_initialScrollDone && items.isNotEmpty) {
        _initialScrollDone = true;
        if (_targetSequence == null) _scrollToEnd();
      } else if (grew &&
          nearBottom &&
          !_prependInProgress &&
          _targetSequence == null) {
        // Do not pull the reader away from older messages; only follow new
        // messages when the viewport was already at the bottom.
        _scrollToEnd();
      }
    }
    final online = ref.watch(networkStatusProvider);
    final config = ref.watch(chatConfigProvider);
    final draft = ref.read(chatPhotoDraftProvider(widget.id).notifier);
    final readThrough = lastReadSequence == null
        ? null
        : items.reversed
              .where(
                (item) =>
                    item.senderId != user?.id &&
                    item.sequence != null &&
                    item.sequence! <= lastReadSequence,
              )
              .firstOrNull
              ?.sequence;
    final quote = _resolveQuote(history);
    String senderName(String senderId) {
      if (user != null && senderId == user.id) return l10n.chatYou;
      if (groupNames != null) {
        return groupNames[senderId] ?? l10n.chatGroupFormerMember;
      }
      return other == null ? l10n.chatTitle : participantName(other);
    }

    return ListenableBuilder(
      listenable: activity,
      builder: (context, _) => ConversationView(
        contextCard: contextCard,
        messages: MessageList(
          scroll: _scroll,
          messageIds: [for (final item in items) item.clientId],
          searchCacheExtent: _targetSequence == null || _targetCacheExtent == 0
              ? null
              : _targetCacheExtent,
          onLoadOlder: history.nextPage == null && history.olderBefore == null
              ? null
              : _loadOlder,
          olderError: _olderError,
          messageBuilder: (context, index) {
            final item = items[index];
            final outgoing = item.outgoing;
            final mine = item.senderId == user?.id;
            final target =
                _targetSequence != null &&
                item.sequence == _targetSequence &&
                (_expectedPinId == null || item.id == _expectedPinId);
            final readByPeer =
                mine &&
                peerReadThrough != null &&
                item.sequence != null &&
                item.sequence! <= peerReadThrough;
            final delivery = switch (outgoing) {
              OutgoingChatMessage(state: OutgoingChatState.failed) =>
                MessageDelivery.failed,
              final outgoing? when queue.sending.contains(outgoing.localId) =>
                MessageDelivery.sending,
              _? => MessageDelivery.waiting,
              null
                  when readByPeer ||
                      (readThrough != null && item.sequence == readThrough) =>
                MessageDelivery.read,
              null => null,
            };
            final bubble = MessageBubble(
              id: item.clientId,
              mine: mine,
              group: groupNames != null,
              sender: groupNames != null && !mine
                  ? senderName(item.senderId)
                  : null,
              text: item.voice == null ? item.text : '',
              translationId: item.voice == null ? item.id : null,
              time: outgoing == null
                  ? chatTime(item.createdAt, user, l10n)
                  : null,
              edited: item.edited,
              viaAssistant: item.viaAssistant,
              forwarded: item.forwarded,
              highlighted: target,
              delivery: delivery,
              deliveryLabel: switch (delivery) {
                MessageDelivery.waiting => outgoingFailureMessage(
                  l10n,
                  online ? outgoing?.failure : OutgoingChatFailure.network,
                ),
                MessageDelivery.sending => l10n.chatMessageSending,
                MessageDelivery.failed => l10n.chatMessageFailed,
                MessageDelivery.read =>
                  readByPeer ? l10n.chatOutgoingRead : l10n.chatIncomingRead,
                null => null,
              },
              quote: item.replyToId == null
                  ? null
                  : QuotePreview(
                      key: ValueKey('chat-quote-${item.clientId}'),
                      text: item.replyTo?.text,
                      sender: item.replyTo == null
                          ? null
                          : senderName(item.replyTo!.senderId),
                    ),
              photos: item.photoIds.isEmpty
                  ? null
                  : item.id == null
                  ? PendingMessagePhotos(
                      key: ValueKey('chat-photos-${item.clientId}'),
                      count: item.photoIds.length,
                    )
                  : DeliveredMessagePhotos(
                      key: ValueKey('chat-photos-${item.clientId}'),
                      chatId: widget.id,
                      messageId: item.id!,
                      count: item.photoIds.length,
                    ),
              documents: item.voice != null
                  ? !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                        ? TextButton.icon(
                            onPressed: blocked || !online
                                ? null
                                : () => unawaited(_openVoice(item)),
                            icon: const Icon(Icons.play_arrow),
                            label: Text(l10n.chatVoicePlay),
                          )
                        : Text(l10n.chatVoiceType)
                  : item.id == null
                  ? (outgoing?.documentIds.isNotEmpty ?? false)
                        ? Text(
                            l10n.chatDocumentPending(
                              outgoing!.documentIds.length,
                            ),
                          )
                        : null
                  : item.documents.isEmpty
                  ? null
                  : ChatMessageDocuments(
                      documents: item.documents,
                      onSave: (doc) =>
                          unawaited(_saveChatDocument(item.id!, doc)),
                    ),
              onActions: item.isPending
                  ? null
                  : () => unawaited(_showMessageActions(item, blocked)),
              onRetry: outgoing == null
                  ? null
                  : () => unawaited(
                      _queue.retry(outgoing.chatId, outgoing.clientId),
                    ),
              onDiscard: outgoing == null
                  ? null
                  : () => unawaited(
                      _queue.discard(outgoing.chatId, outgoing.clientId),
                    ),
            );
            final owner = _reactionSession();
            final messageId = item.id;
            final chatId = widget.id;
            final message = messageId != null && owner != null
                ? Column(
                    crossAxisAlignment: mine
                        ? CrossAxisAlignment.end
                        : CrossAxisAlignment.start,
                    children: [
                      bubble,
                      ChatReactionStrip(
                        overlay: _reactions,
                        id: messageId,
                        blocked: blocked,
                        onChoose: (choice) => unawaited(
                          _chooseReaction(chatId, messageId, owner, choice),
                        ),
                      ),
                    ],
                  )
                : bubble;
            return target
                ? KeyedSubtree(
                    key: _targetKey,
                    child: KeyedSubtree(
                      key: ValueKey('chat-target-${item.sequence}'),
                      child: message,
                    ),
                  )
                : message;
          },
        ),
        notices: [
          if (!online) SavedDataNotice(area: 'chat:history/${widget.id}'),
          if (_jumpError case final error?)
            InlineNotice(
              key: const Key('chat-jump-error'),
              message: error,
              tone: NoticeTone.error,
              action: TextButton(
                key: const Key('chat-jump-retry'),
                onPressed: _retrySearchHit,
                child: Text(l10n.chatMessageRetry),
              ),
            ),
          if (history.syncError != null)
            InlineNotice(
              key: const Key('chat-sync-error'),
              message: l10n.chatSyncFailed,
              tone: NoticeTone.error,
              action: TextButton(
                key: const Key('chat-sync-retry'),
                onPressed: () => unawaited(_history.retrySync()),
                child: Text(l10n.chatMessageRetry),
              ),
            ),
          if (activity.readError case final error?)
            InlineNotice(
              key: const Key('chat-read-error'),
              message: chatFailureMessage(l10n, error),
              tone: NoticeTone.error,
              action: TextButton(
                onPressed: activity.retryRead,
                child: Text(l10n.errorRetry),
              ),
            ),
          if (_actionError case final error?)
            InlineNotice(
              key: const Key('chat-action-error'),
              message: error,
              tone: NoticeTone.error,
            ),
          if (_privacyError case final error?)
            InlineNotice(
              key: const Key('chat-privacy-error'),
              message: error,
              tone: NoticeTone.error,
            ),
          if (_photoNotice case final notice? when notice.isNotEmpty)
            InlineNotice(
              key: const Key('chat-photo-notice'),
              message: notice,
              tone: NoticeTone.error,
            ),
          if (_formError case final error?)
            InlineNotice(
              key: const Key('chat-form-error'),
              message: error,
              tone: NoticeTone.error,
            ),
          if (activity.peerTyping)
            Semantics(
              liveRegion: true,
              child: Text(
                other != null ? l10n.chatTyping : l10n.chatGroupTyping,
                key: const Key('chat-typing'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
        composer: blocked
            ? SafeArea(
                top: false,
                child: SingleChildScrollView(
                  primary: false,
                  padding: const EdgeInsets.all(CampusSpace.sm),
                  child: InlineNotice(
                    key: const Key('chat-blocked-banner'),
                    message: l10n.chatBlockedNotice,
                    tone: NoticeTone.warning,
                  ),
                ),
              )
            : ConversationComposer(
                input: _input,
                maxLength: config.maxMessageLength,
                group: groupNames != null,
                canAttach:
                    _documentBatch == null &&
                    photoDraft.length < config.maxPhotos,
                attachTooltip: l10n.chatAttachmentAdd,
                documentAttachment:
                    _documentBatch == null &&
                        ownSlots.length < chatDocumentMaxCount &&
                        !ownSlots.any((slot) => slot.draft.picking) &&
                        owner != null
                    ? (
                        label: l10n.chatDocumentChoose,
                        onPick: () => unawaited(_pickDocument()),
                      )
                    : null,
                voiceAttachment:
                    owner != null &&
                        user != null &&
                        ref.watch(chatVoiceCaptureAvailableProvider).value ==
                            true
                    ? (
                        label: l10n.chatVoiceRecord,
                        onPick: () => unawaited(_composeVoice()),
                      )
                    : null,
                onAttach: (camera) => unawaited(_attachPhotos(camera)),
                onSend: _send,
                quote: _replyTo == null
                    ? null
                    : QuotePreview(
                        key: const Key('chat-quote'),
                        text: quote?.text,
                        sender: quote == null
                            ? null
                            : senderName(quote.senderId),
                        onCancel: () => setState(() {
                          _replyTo = null;
                          _actionError = null;
                        }),
                      ),
                attachments: photoDraft.isEmpty && ownSlots.isEmpty
                    ? null
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final slot in ownSlots)
                            ChatDocumentDraftTile(
                              key: ObjectKey(slot),
                              draft: slot.draft,
                              sizeLabel: l10n.chatDocumentBytes,
                              problemLabel: (problem) =>
                                  _documentProblem(l10n, problem),
                              removeLabel: l10n.chatDocumentRemove,
                              cancelLabel: l10n.chatDocumentCancel,
                              retryLabel: l10n.chatDocumentRetry,
                              onRemove: () => _removeDocument(slot),
                              onCancel: slot.draft.cancelUpload,
                              onRetry: () => unawaited(_send()),
                            ),
                          if (photoDraft.isNotEmpty)
                            AttachmentStrip(
                              key: const Key('chat-photo-strip'),
                              children: [
                                for (final (index, slot) in photoDraft.indexed)
                                  ComposerAttachment(
                                    key: ValueKey(slot.key),
                                    index: index,
                                    stage: switch (slot.phase) {
                                      ChatPhotoPhase.uploading =>
                                        PhotoStage.uploading,
                                      ChatPhotoPhase.processing =>
                                        PhotoStage.processing,
                                      ChatPhotoPhase.ready => PhotoStage.ready,
                                      ChatPhotoPhase.rejected ||
                                      ChatPhotoPhase.failed =>
                                        PhotoStage.failed,
                                    },
                                    label: switch (slot.phase) {
                                      ChatPhotoPhase.uploading =>
                                        l10n.photoUploading(
                                          (slot.progress * 100).round(),
                                        ),
                                      ChatPhotoPhase.processing =>
                                        l10n.photoProcessing,
                                      ChatPhotoPhase.ready =>
                                        l10n.chatPhotoReady,
                                      ChatPhotoPhase.rejected =>
                                        l10n.chatPhotoInvalid,
                                      ChatPhotoPhase.failed =>
                                        l10n.chatPhotoFailed,
                                    },
                                    preview: slot.bytes == null
                                        ? const PhotoPlaceholder()
                                        : Image.memory(
                                            slot.bytes!,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, _, _) =>
                                                const PhotoPlaceholder(),
                                          ),
                                    progress:
                                        slot.phase == ChatPhotoPhase.uploading
                                        ? slot.progress
                                        : null,
                                    onRemove: () => draft.remove(slot.key),
                                    onRetry: slot.phase == ChatPhotoPhase.failed
                                        ? () => draft.retry(slot.key)
                                        : null,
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

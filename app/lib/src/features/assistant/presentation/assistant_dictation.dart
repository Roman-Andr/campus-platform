import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';

const _channel = MethodChannel('campus/dictation');

/// Turns on-device speech into an editable suffix, never a send action.
class AssistantDictation extends StatefulWidget {
  const AssistantDictation({
    required this.controller,
    required this.enabled,
    required this.maxChars,
    super.key,
  });

  final TextEditingController controller;
  final bool enabled;
  final int? maxChars;

  @override
  State<AssistantDictation> createState() => _AssistantDictationState();
}

class _AssistantDictationState extends State<AssistantDictation> {
  late final Future<bool> _available = _probe();
  Object? _session;
  bool _stopping = false;
  bool _routeActive = true;

  static Future<bool> _probe() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeActive = ModalRoute.isCurrentOf(context) ?? true;
    if (!_routeActive) _invalidateSession();
  }

  @override
  void didUpdateWidget(AssistantDictation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || oldWidget.controller != widget.controller) {
      _invalidateSession();
    }
  }

  @override
  void dispose() {
    _invalidateSession();
    super.dispose();
  }

  void _invalidateSession() {
    if (_session == null) return;
    _session = null;
    _stopping = false;
    unawaited(_cancel());
  }

  Future<void> _cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // The native Activity also stops capture when it leaves the foreground.
    } on MissingPluginException {
      // The platform method is optional.
    }
  }

  Future<void> _start() async {
    if (!widget.enabled ||
        !_routeActive ||
        ModalRoute.of(context)?.isCurrent == false ||
        _session != null) {
      return;
    }
    final session = Object();
    setState(() => _session = session);
    final language = Localizations.localeOf(context).languageCode;
    try {
      final spoken = await _channel
          .invokeMethod<String>('start', language)
          .timeout(const Duration(seconds: 45));
      if (!mounted ||
          _session != session ||
          !widget.enabled ||
          !_routeActive ||
          ModalRoute.of(context)?.isCurrent == false ||
          spoken == null) {
        return;
      }
      final words = spoken.trim();
      if (words.isEmpty) return;
      final draft = widget.controller.text;
      final separator = draft.isEmpty || draft.trimRight() != draft ? '' : ' ';
      final text = '$draft$separator$words';
      final maxChars = widget.maxChars;
      if (maxChars == null || text.runes.length > maxChars) {
        _notice(context.l10n.assistantDictationTooLong);
        return;
      }
      widget.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } on PlatformException catch (error) {
      if (mounted && _session == session) {
        final l10n = context.l10n;
        _notice(switch (error.code) {
          'permission' => l10n.assistantDictationPermission,
          'noSpeech' => l10n.assistantDictationNoSpeech,
          _ => l10n.assistantDictationUnavailable,
        });
      }
    } on MissingPluginException {
      if (mounted && _session == session) {
        _notice(context.l10n.assistantDictationUnavailable);
      }
    } on TimeoutException {
      if (mounted && _session == session) {
        unawaited(_cancel());
        _notice(context.l10n.assistantDictationUnavailable);
      }
    } finally {
      if (mounted && _session == session) {
        setState(() {
          _session = null;
          _stopping = false;
        });
      }
    }
  }

  Future<void> _stop() async {
    if (_session == null || _stopping) return;
    final session = _session;
    setState(() => _stopping = true);
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      if (mounted && _session == session) _stopFailed();
    } on MissingPluginException {
      if (mounted && _session == session) _stopFailed();
    }
  }

  void _stopFailed() {
    setState(_invalidateSession);
    _notice(context.l10n.assistantDictationUnavailable);
  }

  void _notice(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _available,
    builder: (context, snapshot) {
      if (snapshot.data != true) return const SizedBox.shrink();
      final l10n = context.l10n;
      final recording = _session != null;
      return IconButton(
        onPressed: !widget.enabled || _stopping
            ? null
            : (recording ? _stop : _start),
        tooltip: _stopping
            ? l10n.assistantDictationProcessing
            : recording
            ? l10n.assistantDictationStop
            : l10n.assistantDictationStart,
        color: recording ? Theme.of(context).colorScheme.error : null,
        icon: Icon(
          _stopping
              ? Icons.more_horiz
              : recording
              ? Icons.stop_circle_outlined
              : Icons.mic_none,
        ),
      );
    },
  );
}

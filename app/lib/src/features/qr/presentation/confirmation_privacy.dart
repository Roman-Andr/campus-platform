import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('campus/confirmation_privacy');
bool get _android => !kIsWeb && Platform.isAndroid;

int _visibleSurfaces = 0;
Future<bool>? _protection;

Future<bool> _protect() {
  _visibleSurfaces++;
  return _protection ??= _setProtected(true);
}

Future<bool> _setProtected(bool enabled) async {
  try {
    return await _channel.invokeMethod<bool>('protect', enabled) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

void _release() {
  _visibleSurfaces--;
  if (_visibleSurfaces != 0) return;
  // Let the replacement paint before releasing the Android window flag.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_visibleSurfaces == 0 && _protection != null) {
      _protection = null;
      unawaited(_setProtected(false));
    }
  });
}

/// Keeps credentials out of Android captures and hides them off-route or
/// while the app is inactive. The caller supplies safe, actionable semantics.
class PrivateConfirmation extends StatefulWidget {
  const PrivateConfirmation({
    required this.child,
    this.placeholder = const SizedBox.shrink(),
    this.keepMountedWhenInactive = false,
    super.key,
  });

  final Widget child;
  final Widget placeholder;
  final bool keepMountedWhenInactive;

  @override
  State<PrivateConfirmation> createState() => _PrivateConfirmationState();
}

class _PrivateConfirmationState extends State<PrivateConfirmation>
    with WidgetsBindingObserver {
  bool _current = true;
  bool _foreground = false;
  bool _held = false;
  bool _protected = false;
  bool _hasPresented = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground = _isForeground(binding.lifecycleState);
  }

  bool _isForeground(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() {
      _foreground = _isForeground(state);
      _sync();
    });
  }

  void _sync() {
    if (!_android) return;
    final active = _current && _foreground;
    if (_held == active) return;
    _held = active;
    if (active) {
      unawaited(
        _protect().then((protected) {
          if (mounted && _held) setState(() => _protected = protected);
        }),
      );
    } else {
      _protected = false;
      _release();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_held) _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _current && _foreground && (!_android || _protected);
    if (visible) _hasPresented = true;
    if (!widget.keepMountedWhenInactive || !_current || !_hasPresented) {
      return visible ? widget.child : widget.placeholder;
    }
    return Visibility(
      visible: visible,
      maintainState: true,
      replacement: widget.placeholder,
      child: widget.child,
    );
  }
}

/// Copies an explicitly requested credential without an Android clipboard
/// preview. The value is never used as feedback or as a semantic label.
Future<void> copyConfirmationCode(String value) {
  if (!_android) return Clipboard.setData(ClipboardData(text: value));
  return _channel.invokeMethod<void>('copy', value);
}

Future<void> openConfirmationCameraSettings() async {
  if (!_android) return;
  try {
    await _channel.invokeMethod<void>('cameraSettings');
  } on PlatformException {
    // The retry action stays available in the camera feedback.
  } on MissingPluginException {
    // The retry action stays available in the camera feedback.
  }
}

/// Editable credentials keep their value out of widget diagnostics.
class PrivateCodeController extends TextEditingController {
  @override
  String toString() => 'PrivateCodeController';
}

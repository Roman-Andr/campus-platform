import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('campus/confirmation_privacy');

@visibleForTesting
bool debugUseAndroidConfirmationPrivacy = false;

bool get _android =>
    !kIsWeb &&
    (Platform.isAndroid || (kDebugMode && debugUseAndroidConfirmationPrivacy));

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
  }) : inputFocusNode = null,
       available = true;

  const PrivateConfirmation.input({
    required this.child,
    required FocusNode focusNode,
    this.available = true,
    super.key,
  }) : inputFocusNode = focusNode,
       keepMountedWhenInactive = true,
       placeholder = const SizedBox(
         height: kMinInteractiveDimension,
         child: Icon(Icons.lock_outline),
       );

  final Widget child;
  final Widget placeholder;
  final bool keepMountedWhenInactive;

  /// Keeps a native editor mounted and restores its focus on return.
  final FocusNode? inputFocusNode;
  final bool available;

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
  bool _restoreInputFocus = false;

  bool get _visible =>
      widget.available && _current && _foreground && (!_android || _protected);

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
    // The OS can suspend Flutter before the hidden editor's frame is drawn.
    // Keep the window protected while a mounted editor is in the background.
    final active =
        _current &&
        (_foreground || (_protected && widget.inputFocusNode != null));
    if (_held == active) return;
    _held = active;
    if (active) {
      final protection = _protect();
      unawaited(
        protection.then((protected) {
          if (mounted && _held && identical(_protection, protection)) {
            setState(() => _protected = protected);
          }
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
    final visible = _visible;
    final focus = widget.inputFocusNode;
    if (!visible && (focus?.hasFocus ?? false)) _restoreInputFocus = true;
    if (visible && _restoreInputFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _visible && _restoreInputFocus) {
          _restoreInputFocus = false;
          widget.inputFocusNode?.requestFocus();
        }
      });
    }

    if (visible) _hasPresented = true;
    if (!_hasPresented ||
        !widget.keepMountedWhenInactive ||
        (!_current && focus == null)) {
      return visible ? widget.child : widget.placeholder;
    }
    final retained = Visibility(
      visible: visible,
      maintainState: true,
      child: widget.child,
    );
    if (focus == null) return retained;
    return Stack(
      fit: StackFit.passthrough,
      children: [retained, if (!visible) widget.placeholder],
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

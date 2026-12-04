import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'realtime_config.g.dart';

/// Address and backoff parameters of the Centrifugo client.
///
/// The default targets the development stand of `infra/` where Centrifugo
/// publishes its client endpoint directly on `127.0.0.1:8001`. A build for
/// the staging stand or production uses the public Caddy route:
/// `--dart-define=CAMPUS_REALTIME_URL=wss://campus.example/connection/websocket`.
class RealtimeConfig {
  const RealtimeConfig({
    required this.url,
    required this.minReconnectDelay,
    required this.maxReconnectDelay,
    required this.minResubscribeDelay,
    required this.maxResubscribeDelay,
    required this.tokenRefreshMargin,
    this.reconnectBannerDelay = _defaultReconnectBannerDelay,
  }) : assert(minReconnectDelay <= maxReconnectDelay),
       assert(minResubscribeDelay <= maxResubscribeDelay);

  static const _defaultReconnectBannerDelay = Duration(
    milliseconds: int.fromEnvironment(
      'CAMPUS_REALTIME_RECONNECT_BANNER_DELAY_MS',
      defaultValue: 3000,
    ),
  );

  /// Reads build-time configuration; values are documented in the app
  /// README.
  factory RealtimeConfig.fromEnvironment() => RealtimeConfig(
    url: Uri.parse(_overrideUrl.isNotEmpty ? _overrideUrl : _defaultEndpoint),
    minReconnectDelay: const Duration(
      milliseconds: int.fromEnvironment(
        'CAMPUS_REALTIME_RECONNECT_MIN_MS',
        defaultValue: 500,
      ),
    ),
    maxReconnectDelay: const Duration(
      milliseconds: int.fromEnvironment(
        'CAMPUS_REALTIME_RECONNECT_MAX_MS',
        defaultValue: 30000,
      ),
    ),
    minResubscribeDelay: const Duration(
      milliseconds: int.fromEnvironment(
        'CAMPUS_REALTIME_RESUBSCRIBE_MIN_MS',
        defaultValue: 500,
      ),
    ),
    maxResubscribeDelay: const Duration(
      milliseconds: int.fromEnvironment(
        'CAMPUS_REALTIME_RESUBSCRIBE_MAX_MS',
        defaultValue: 30000,
      ),
    ),
    tokenRefreshMargin: const Duration(
      seconds: int.fromEnvironment(
        'CAMPUS_REALTIME_TOKEN_MARGIN',
        defaultValue: 30,
      ),
    ),
  );

  static const _overrideUrl = String.fromEnvironment('CAMPUS_REALTIME_URL');

  static String get _defaultEndpoint {
    if (!kIsWeb) return 'ws://localhost:8001/connection/websocket';
    final origin = Uri.parse(Uri.base.origin);
    return origin
        .replace(
          scheme: origin.scheme == 'https' ? 'wss' : 'ws',
          path: '/connection/websocket',
        )
        .toString();
  }

  /// WebSocket endpoint of Centrifugo (its client transport).
  final Uri url;

  /// The first and the longest pause between connection attempts.
  final Duration minReconnectDelay;
  final Duration maxReconnectDelay;

  /// The same for repeated subscription attempts after an error.
  final Duration minResubscribeDelay;
  final Duration maxResubscribeDelay;

  /// An access or subscription token that expires within this margin is
  /// renewed before it is reused.
  final Duration tokenRefreshMargin;

  /// How long automatic recovery can run before showing the status banner.
  final Duration reconnectBannerDelay;
}

@Riverpod(keepAlive: true)
RealtimeConfig realtimeConfig(Ref ref) => RealtimeConfig.fromEnvironment();

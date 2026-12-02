import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'chat_config.g.dart';

/// Client-side parameters of personal chats.
///
/// The message length matches `CAMPUS_CHAT_MESSAGE_MAX_LENGTH` of the server
/// (ТЗ, Приложение 4). Values come from `--dart-define` at build time.
class ChatConfig {
  const ChatConfig({
    required this.maxMessageLength,
    this.maxPhotos = 10,
    this.typingIdle = const Duration(seconds: 3),
    this.typingPoll = const Duration(seconds: 2),
    this.retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
      Duration(seconds: 30),
    ],
  });

  factory ChatConfig.fromEnvironment() => const ChatConfig(
    maxMessageLength: int.fromEnvironment(
      'CAMPUS_CHAT_MESSAGE_MAX_LENGTH',
      defaultValue: 4000,
    ),
    // ignore: avoid_redundant_argument_values
    maxPhotos: int.fromEnvironment('CAMPUS_CHAT_PHOTO_LIMIT', defaultValue: 10),
  );

  final int maxMessageLength;

  /// Photos in one message; the server's `CAMPUS_CHAT_PHOTO_LIMIT`
  /// (ТЗ, Приложение 4).
  final int maxPhotos;

  /// Idle time before the composer clears its typing flag.
  final Duration typingIdle;

  /// Refresh cadence when typing expiration is unknown or already past.
  /// The presence list contains flags without their expiration timestamps.
  final Duration typingPoll;

  /// Pauses of the outgoing queue after a retryable failure; the last one
  /// repeats until the message is delivered or the user retries by hand.
  final List<Duration> retryDelays;
}

@Riverpod(keepAlive: true)
ChatConfig chatConfig(Ref ref) => ChatConfig.fromEnvironment();

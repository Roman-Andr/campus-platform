import 'package:flutter/services.dart';

/// Notification reference verified by Android against the current binding.
class AndroidPushReference {
  const AndroidPushReference(this.id, this.sequence);

  static AndroidPushReference? fromPlatform(Map<String, String>? data) {
    final id = data?['notification_id'];
    final sequence = int.tryParse(data?['sequence'] ?? '');
    if (id == null || sequence == null || sequence <= 0) return null;
    return AndroidPushReference(id, sequence);
  }

  final String id;
  final int sequence;
}

/// Android owns the persistent account gate so FCM can deliver while the
/// Flutter engine is absent. The app supplies the current session and copy.
class AndroidPush {
  const AndroidPush([
    this.channel = const MethodChannel('campus/android_push'),
  ]);

  final MethodChannel channel;

  void listen({
    required void Function() changed,
    required void Function() received,
  }) {
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'changed':
          changed();
        case 'received':
          received();
      }
    });
  }

  void stopListening() => channel.setMethodCallHandler(null);

  Future<bool> available() async =>
      await channel.invokeMethod<bool>('available') ?? false;

  Future<bool> permission() async =>
      await channel.invokeMethod<bool>('permission') ?? false;

  Future<bool?> notificationsEnabled() =>
      channel.invokeMethod<bool>('notificationsEnabled');

  Future<String?> token() => channel.invokeMethod<String>('token');

  Future<void> activate({
    required String account,
    required String token,
    required Map<String, String> copy,
    required bool allowText,
  }) async {
    final saved = await channel.invokeMethod<bool>('activate', {
      'account': account,
      'token': token,
      'copy': copy,
      'allowText': allowText,
    });
    if (saved != true) throw PlatformException(code: 'push_activate');
  }

  Future<void> clear() async {
    if (await channel.invokeMethod<bool>('clear') != true) {
      throw PlatformException(code: 'push_clear');
    }
  }

  Future<AndroidPushReference?> takeOpen() async =>
      AndroidPushReference.fromPlatform(
        await channel.invokeMapMethod<String, String>('takeOpen'),
      );
}

/// The Activity normally settles by its own deadline. Independently release
/// the Dart share queue if the platform bridge disappears without a result.
Future<T?> awaitAssistantShareRead<T>(
  Future<T?> reply, {
  Duration limit = const Duration(seconds: 10),
}) => reply.then<T?>((value) => value).timeout(limit, onTimeout: () => null);

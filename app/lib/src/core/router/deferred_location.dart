/// Stores only a known internal destination while authentication/profile gates
/// run. Query strings (such as chat message anchors) survive the redirect.
class DeferredLocation {
  String? _value;

  void remember(Uri uri) {
    if (uri.hasScheme ||
        uri.hasAuthority ||
        !uri.path.startsWith('/') ||
        uri.path.startsWith('//')) {
      return;
    }
    _value = uri.toString();
  }

  String? take() {
    final value = _value;
    _value = null;
    return value;
  }
}

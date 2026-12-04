import 'dart:async';

/// Observes editor input once per change. The first observation is the
/// restored form, so simply visiting an editor does not create a draft.
class DraftAutosave<T> {
  DraftAutosave(this.equals);

  final bool Function(T, T) equals;
  T? _previous;

  void observe(
    T snapshot,
    Future<void> Function() save,
    void Function() onError,
  ) {
    final previous = _previous;
    if (previous != null && equals(previous, snapshot)) return;
    _previous = snapshot;
    if (previous == null) return;
    scheduleMicrotask(() async {
      try {
        await save();
      } catch (_) {
        onError();
      }
    });
  }
}

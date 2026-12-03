// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'feed_filters.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Feed filters selected by the user, restored on the next app start.

@ProviderFor(FeedFilterSelection)
final feedFilterSelectionProvider = FeedFilterSelectionFamily._();

/// Feed filters selected by the user, restored on the next app start.
final class FeedFilterSelectionProvider
    extends $AsyncNotifierProvider<FeedFilterSelection, FeedFilters> {
  /// Feed filters selected by the user, restored on the next app start.
  FeedFilterSelectionProvider._({
    required FeedFilterSelectionFamily super.from,
    required bool super.argument,
  }) : super(
         retry: null,
         name: r'feedFilterSelectionProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$feedFilterSelectionHash();

  @override
  String toString() {
    return r'feedFilterSelectionProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  FeedFilterSelection create() => FeedFilterSelection();

  @override
  bool operator ==(Object other) {
    return other is FeedFilterSelectionProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$feedFilterSelectionHash() =>
    r'86063e1eaf9a03bdd033273268bdbec0a6421f09';

/// Feed filters selected by the user, restored on the next app start.

final class FeedFilterSelectionFamily extends $Family
    with
        $ClassFamilyOverride<
          FeedFilterSelection,
          AsyncValue<FeedFilters>,
          FeedFilters,
          FutureOr<FeedFilters>,
          bool
        > {
  FeedFilterSelectionFamily._()
    : super(
        retry: null,
        name: r'feedFilterSelectionProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Feed filters selected by the user, restored on the next app start.

  FeedFilterSelectionProvider call({bool items = false}) =>
      FeedFilterSelectionProvider._(argument: items, from: this);

  @override
  String toString() => r'feedFilterSelectionProvider';
}

/// Feed filters selected by the user, restored on the next app start.

abstract class _$FeedFilterSelection extends $AsyncNotifier<FeedFilters> {
  late final _$args = ref.$arg as bool;
  bool get items => _$args;

  FutureOr<FeedFilters> build({bool items = false});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<FeedFilters>, FeedFilters>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<FeedFilters>, FeedFilters>,
              AsyncValue<FeedFilters>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(items: _$args));
  }
}

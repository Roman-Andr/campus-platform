// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'public_profile.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The profile of [userId] as the server shows it to the signed-in user.
///
/// Loaded on every opening: what the reader may see depends on the owner's
/// settings and on their shared interactions, both of which change.

@ProviderFor(publicProfile)
final publicProfileProvider = PublicProfileFamily._();

/// The profile of [userId] as the server shows it to the signed-in user.
///
/// Loaded on every opening: what the reader may see depends on the owner's
/// settings and on their shared interactions, both of which change.

final class PublicProfileProvider
    extends
        $FunctionalProvider<
          AsyncValue<PublicProfile>,
          PublicProfile,
          FutureOr<PublicProfile>
        >
    with $FutureModifier<PublicProfile>, $FutureProvider<PublicProfile> {
  /// The profile of [userId] as the server shows it to the signed-in user.
  ///
  /// Loaded on every opening: what the reader may see depends on the owner's
  /// settings and on their shared interactions, both of which change.
  PublicProfileProvider._({
    required PublicProfileFamily super.from,
    required String super.argument,
  }) : super(
         retry: publicProfileRetry,
         name: r'publicProfileProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$publicProfileHash();

  @override
  String toString() {
    return r'publicProfileProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<PublicProfile> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<PublicProfile> create(Ref ref) {
    final argument = this.argument as String;
    return publicProfile(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PublicProfileProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$publicProfileHash() => r'974c4039a59e119cedcea6a140935bb0a3ac1dea';

/// The profile of [userId] as the server shows it to the signed-in user.
///
/// Loaded on every opening: what the reader may see depends on the owner's
/// settings and on their shared interactions, both of which change.

final class PublicProfileFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<PublicProfile>, String> {
  PublicProfileFamily._()
    : super(
        retry: publicProfileRetry,
        name: r'publicProfileProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The profile of [userId] as the server shows it to the signed-in user.
  ///
  /// Loaded on every opening: what the reader may see depends on the owner's
  /// settings and on their shared interactions, both of which change.

  PublicProfileProvider call(String userId) =>
      PublicProfileProvider._(argument: userId, from: this);

  @override
  String toString() => r'publicProfileProvider';
}

/// Who sees the dormitory, faculty and course of the signed-in user.
///
/// Read from the server on every opening, so a change made on another device
/// is shown here too.

@ProviderFor(DetailsPolicyController)
final detailsPolicyControllerProvider = DetailsPolicyControllerProvider._();

/// Who sees the dormitory, faculty and course of the signed-in user.
///
/// Read from the server on every opening, so a change made on another device
/// is shown here too.
final class DetailsPolicyControllerProvider
    extends $AsyncNotifierProvider<DetailsPolicyController, DetailsPolicy> {
  /// Who sees the dormitory, faculty and course of the signed-in user.
  ///
  /// Read from the server on every opening, so a change made on another device
  /// is shown here too.
  DetailsPolicyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: publicProfileRetry,
        name: r'detailsPolicyControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$detailsPolicyControllerHash();

  @$internal
  @override
  DetailsPolicyController create() => DetailsPolicyController();
}

String _$detailsPolicyControllerHash() =>
    r'964029a2126f9e649353e3e4cffbb0b8e9d7c46f';

/// Who sees the dormitory, faculty and course of the signed-in user.
///
/// Read from the server on every opening, so a change made on another device
/// is shown here too.

abstract class _$DetailsPolicyController extends $AsyncNotifier<DetailsPolicy> {
  FutureOr<DetailsPolicy> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<DetailsPolicy>, DetailsPolicy>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<DetailsPolicy>, DetailsPolicy>,
              AsyncValue<DetailsPolicy>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

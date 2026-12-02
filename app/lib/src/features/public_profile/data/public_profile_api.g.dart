// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'public_profile_api.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(publicProfileApi)
final publicProfileApiProvider = PublicProfileApiProvider._();

final class PublicProfileApiProvider
    extends
        $FunctionalProvider<
          PublicProfileApi,
          PublicProfileApi,
          PublicProfileApi
        >
    with $Provider<PublicProfileApi> {
  PublicProfileApiProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'publicProfileApiProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$publicProfileApiHash();

  @$internal
  @override
  $ProviderElement<PublicProfileApi> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PublicProfileApi create(Ref ref) {
    return publicProfileApi(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PublicProfileApi value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PublicProfileApi>(value),
    );
  }
}

String _$publicProfileApiHash() => r'5f008f2619ec0cbfd6fd29ec7e108ac90da141dd';

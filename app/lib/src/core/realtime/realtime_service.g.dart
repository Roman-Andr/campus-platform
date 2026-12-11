// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'realtime_service.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The Centrifugo client of this app installation.
///
/// The SDK obtains a credential for each connection and refreshes
/// subscription tokens through the API. Tests replace
/// this provider with a fake `Client`.

@ProviderFor(realtimeClient)
final realtimeClientProvider = RealtimeClientProvider._();

/// The Centrifugo client of this app installation.
///
/// The SDK obtains a credential for each connection and refreshes
/// subscription tokens through the API. Tests replace
/// this provider with a fake `Client`.

final class RealtimeClientProvider
    extends $FunctionalProvider<Client, Client, Client>
    with $Provider<Client> {
  /// The Centrifugo client of this app installation.
  ///
  /// The SDK obtains a credential for each connection and refreshes
  /// subscription tokens through the API. Tests replace
  /// this provider with a fake `Client`.
  RealtimeClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'realtimeClientProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$realtimeClientHash();

  @$internal
  @override
  $ProviderElement<Client> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Client create(Ref ref) {
    return realtimeClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Client value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Client>(value),
    );
  }
}

String _$realtimeClientHash() => r'1012a4e68f677b2839d57b294509d18224353114';

/// Lifecycle of realtime subscriptions of the signed-in session.
///
/// The client connects lazily with the first subscription and keeps one
/// Centrifugo subscription per channel no matter how many listeners use it.
/// Sign-out or a revoked session disconnects, drops every subscription and
/// forgets the tokens. The app disconnects in the background and reloads the
/// state through the API when it returns, so old data is not shown as
/// current.

@ProviderFor(RealtimeService)
final realtimeServiceProvider = RealtimeServiceProvider._();

/// Lifecycle of realtime subscriptions of the signed-in session.
///
/// The client connects lazily with the first subscription and keeps one
/// Centrifugo subscription per channel no matter how many listeners use it.
/// Sign-out or a revoked session disconnects, drops every subscription and
/// forgets the tokens. The app disconnects in the background and reloads the
/// state through the API when it returns, so old data is not shown as
/// current.
final class RealtimeServiceProvider
    extends $NotifierProvider<RealtimeService, RealtimeStatus> {
  /// Lifecycle of realtime subscriptions of the signed-in session.
  ///
  /// The client connects lazily with the first subscription and keeps one
  /// Centrifugo subscription per channel no matter how many listeners use it.
  /// Sign-out or a revoked session disconnects, drops every subscription and
  /// forgets the tokens. The app disconnects in the background and reloads the
  /// state through the API when it returns, so old data is not shown as
  /// current.
  RealtimeServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'realtimeServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$realtimeServiceHash();

  @$internal
  @override
  RealtimeService create() => RealtimeService();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RealtimeStatus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RealtimeStatus>(value),
    );
  }
}

String _$realtimeServiceHash() => r'5b91170b0330573cbe65f8b75dc27a3abf0ebac3';

/// Lifecycle of realtime subscriptions of the signed-in session.
///
/// The client connects lazily with the first subscription and keeps one
/// Centrifugo subscription per channel no matter how many listeners use it.
/// Sign-out or a revoked session disconnects, drops every subscription and
/// forgets the tokens. The app disconnects in the background and reloads the
/// state through the API when it returns, so old data is not shown as
/// current.

abstract class _$RealtimeService extends $Notifier<RealtimeStatus> {
  RealtimeStatus build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RealtimeStatus, RealtimeStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RealtimeStatus, RealtimeStatus>,
              RealtimeStatus,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

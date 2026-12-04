import 'dart:async';
import 'dart:convert';

import 'package:campus/src/app.dart';
import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/api/api_config.dart';
import 'package:campus/src/core/api/client_info.dart';
import 'package:campus/src/core/api/network_status.dart';
import 'package:campus/src/core/auth/auth_session.dart';
import 'package:campus/src/core/auth/auth_storage.dart';
import 'package:campus/src/core/database/app_database.dart';
import 'package:campus/src/core/database/offline_snapshot.dart';
import 'package:campus/src/core/photos/photo_image.dart';
import 'package:campus/src/core/realtime/realtime_failure.dart';
import 'package:campus/src/core/realtime/realtime_service.dart';
import 'package:campus/src/features/listings/data/feed_filters_repository.dart';
import 'package:campus/src/features/listings/data/item_draft_store.dart';
import 'package:campus/src/features/listings/data/listings_repository.dart';
import 'package:campus/src/features/listings/data/my_cache.dart';
import 'package:campus/src/features/listings/domain/feed.dart';
import 'package:campus/src/features/qr/application/offline_qr_meeting.dart';
import 'package:campus/src/features/settings/application/settings_controller.dart';
import 'package:campus/src/features/settings/data/settings_repository.dart';
import 'package:campus/src/features/settings/domain/app_settings.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show Key, MemoryImage, RepaintBoundary;

import '../core/realtime/fake_centrifuge.dart';
import 'fake_api.dart';

/// Creates an in-memory database closed at the end of the test.
AppDatabase createTestDatabase() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final database = AppDatabase(NativeDatabase.memory());
  addTearDown(database.close);
  return database;
}

/// Creates a container backed by [database] and disposed after the test.
ProviderContainer createTestContainer(AppDatabase database) {
  final container = ProviderContainer(
    overrides: [appDatabaseProvider.overrideWithValue(database)],
  );
  addTearDown(container.dispose);
  return container;
}

/// Refresh token of a signed-in user in tests.
const testRefreshToken = 'refresh-token-secret';

/// Contents of the secure storage of a device with a signed-in user.
const signedInStorage = {
  AuthStorage.refreshTokenKey: testRefreshToken,
  AuthStorage.cacheNamespaceKey: 'test-session-cache',
  AuthStorage.deviceIdKey: '01890a5d-ac96-774b-bcce-b302099a8057',
};

/// Replaces the server, the device network and the settings storage:
/// requests go to [adapter], network changes come from [network] (none by
/// default), settings are kept in [settings], the secure storage starts
/// with [secure] (no session by default).
List<Override> apiOverrides({
  FakeHttpAdapter? adapter,
  ListingsCache? cache,
  MyCache? myCache,
  Stream<bool>? network,
  SettingsRepository? settings,
  FeedFiltersRepository? filters,
  PhotoImageFactory? photoImageFactory,
  Map<String, String> secure = const {},
  List<Override> overrides = const [],
}) {
  FlutterSecureStorage.setMockInitialValues(Map.of(secure));
  return _overrides(
    adapter,
    network,
    settings,
    cache,
    myCache,
    filters,
    photoImageFactory,
    overrides,
  );
}

List<Override> _overrides(
  FakeHttpAdapter? adapter,
  Stream<bool>? network,
  SettingsRepository? settings,
  ListingsCache? cache,
  MyCache? myCache,
  FeedFiltersRepository? filters,
  PhotoImageFactory? photoImageFactory,
  List<Override> overrides,
) => [
  if (!overrides.any(
    (override) => override.origin == offlineCacheDatabaseProvider,
  ))
    offlineCacheDatabaseProvider.overrideWithValue(null),
  listingsCacheProvider.overrideWithValue(cache ?? InMemoryListingsCache()),
  myCacheProvider.overrideWithValue(myCache ?? InMemoryMyCache()),
  if (!overrides.any((override) => override.origin == itemDraftStoreProvider))
    itemDraftStoreProvider.overrideWithValue(InMemoryItemDraftStore()),
  offlineQrSavedMeetingsProvider.overrideWith((ref) => Stream.value(const {})),
  offlineQrScannedMeetingsProvider.overrideWith(
    (ref) => Stream.value(const []),
  ),
  feedFiltersRepositoryProvider.overrideWithValue(
    filters ?? InMemoryFeedFiltersRepository(),
  ),
  settingsRepositoryProvider.overrideWithValue(
    settings ?? InMemorySettingsRepository(),
  ),
  apiConfigProvider.overrideWithValue(testApiConfig),
  photoImageProvider.overrideWithValue(
    photoImageFactory ??
        (url, {required cacheKey}) => MemoryImage(transparentPng),
  ),
  clientInfoProvider.overrideWithValue(testClientInfo),
  apiHttpAdapterProvider.overrideWithValue(adapter ?? FakeHttpAdapter()),
  if (!overrides.any((override) => override.origin == realtimeClientProvider))
    realtimeClientProvider.overrideWith((ref) {
      // Fixture apps use the HTTP adapter and have no realtime broker. Tests
      // that exercise publications can supply their own client.
      final client = FakeCentrifugeClient()
        ..connectionToken = () async => throw const RealtimeApiException(
          RealtimeFailure(RealtimeFailureKind.unavailable),
        );
      ref.onDispose(() => unawaited(client.close()));
      return client;
    }),
  networkAvailabilityProvider.overrideWith(
    (ref) => network ?? const Stream.empty(),
  ),
  ...overrides,
];

/// Keeps settings in memory: widget tests run in a fake-async zone where
/// real database I/O does not complete. Drift storage is covered by unit
/// tests.
class InMemorySettingsRepository implements SettingsRepository {
  InMemorySettingsRepository([this.saved = const AppSettings()]);

  AppSettings saved;

  @override
  Future<AppSettings> load() async => saved;

  @override
  Future<void> save(AppSettings settings) async => saved = settings;
}

extension PumpCampusApp on WidgetTester {
  /// Starts the app the way `main` does: settings and the session are
  /// loaded first. A user is signed in unless [secure] says otherwise.
  Future<ProviderContainer> pumpCampusApp(
    SettingsRepository repository, {
    FakeHttpAdapter? adapter,
    ListingsCache? cache,
    MyCache? myCache,
    Stream<bool>? network,
    FeedFiltersRepository? filters,
    PhotoImageFactory? photoImageFactory,
    Map<String, String> secure = signedInStorage,
    Key? repaintBoundaryKey,
    List<Override> overrides = const [],
  }) async {
    final container = ProviderContainer(
      overrides: apiOverrides(
        adapter: adapter,
        cache: cache,
        myCache: myCache,
        network: network,
        settings: repository,
        filters: filters,
        photoImageFactory: photoImageFactory,
        secure: secure,
        overrides: overrides,
      ),
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    await container.read(authStatusProvider.future);
    final app = UncontrolledProviderScope(
      container: container,
      child: const CampusApp(),
    );
    await pumpWidget(
      repaintBoundaryKey == null
          ? app
          : RepaintBoundary(key: repaintBoundaryKey, child: app),
    );
    await pumpAndSettle();
    return container;
  }
}

/// Cache double for widget tests; real Drift is exercised in unit tests.
class InMemoryListingsCache implements ListingsCache {
  final pages = <String, PageListingOutput>{};
  @override
  Future<PageListingOutput?> load(String owner, String key) async =>
      pages['$owner/$key'];
  @override
  Future<void> save(String owner, String key, PageListingOutput page) async {
    pages['$owner/$key'] = page;
  }

  @override
  Future<void> clear() async => pages.clear();
}

/// Filter storage double for widget tests; Drift is covered by unit tests.
class InMemoryFeedFiltersRepository implements FeedFiltersRepository {
  InMemoryFeedFiltersRepository([this.saved = FeedFilters.none]);

  FeedFilters saved;
  FeedFilters savedItems = FeedFilters.none;

  @override
  Future<FeedFilters> load({bool items = false}) async =>
      items ? savedItems : saved;

  @override
  Future<void> save(FeedFilters filters, {bool items = false}) async {
    if (items) {
      savedItems = filters;
    } else {
      saved = filters;
    }
  }
}

/// A 1×1 transparent PNG: network photos are not fetched in widget tests.
final transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

class InMemoryMyCache implements MyCache {
  final pages = <String, Map<String, Object?>>{};
  @override
  Future<Map<String, Object?>?> load(String owner, String key) async =>
      pages['$owner/$key'];
  @override
  Future<void> save(String owner, String key, Map<String, Object?> page) async {
    pages['$owner/$key'] = page;
  }
}

class InMemoryItemDraftStore implements ItemDraftStore {
  final _drafts = <(String, String), ItemDraft>{};

  @override
  Future<ItemDraft?> load(String owner, String entry) async =>
      _drafts[(owner, entry)];

  @override
  Future<void> save(String owner, String entry, ItemDraft draft) async {
    _drafts[(owner, entry)] = draft;
  }

  @override
  Future<void> updateForm(String owner, String entry, ItemDraft draft) async {
    _drafts[(owner, entry)] = ItemDraft(
      draft.form,
      _drafts[(owner, entry)]!.photos,
    );
  }

  @override
  Future<void> remove(String owner, String entry) async {
    _drafts.remove((owner, entry));
  }
}

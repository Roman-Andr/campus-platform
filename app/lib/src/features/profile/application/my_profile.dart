import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/account_restriction.dart';
import '../../../core/auth/auth_session.dart';
import '../../../core/database/offline_snapshot.dart';

part 'my_profile.g.dart';

/// The signed-in user's account and profile, as the server keeps it;
/// `null` when nobody is signed in.
///
/// Loaded from the server after every sign-in and app start, so a profile
/// filled in on another device is the same here.
@Riverpod(keepAlive: true)
class MyProfile extends _$MyProfile {
  @override
  Future<UserOutput?> build() async {
    final status = ref.watch(authStatusProvider.select((value) => value.value));
    if (status != AuthenticationStatus.authenticated ||
        ref.watch(
          accountRestrictionProvider.select((value) => value != null),
        )) {
      return null;
    }
    final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
    ref.onDispose(lifecycle.dispose);
    return offlineSnapshot<UserOutput>(
      ref,
      'profile',
      fetch: ref.read(campusApiProvider).profile.getMe,
      decode: UserOutput.fromJson,
      encode: (user) => user.toJson(),
    );
  }

  /// Saves the whole profile; throws when the server rejects it.
  Future<void> save(ProfileInput profile) async {
    final user = await ref
        .read(campusApiProvider)
        .profile
        .updateProfile(body: profile);
    state = AsyncData(user);
  }

  /// Changes the real name; throws when the server rejects it, e.g. with
  /// `name_change_too_soon` and the date of the next possible change.
  Future<void> changeName({
    required String firstName,
    required String lastName,
  }) async {
    final user = await ref
        .read(campusApiProvider)
        .profile
        .changeName(
          body: NameInput(firstName: firstName, lastName: lastName),
        );
    state = AsyncData(user);
  }
}

/// Campus cities, by name in the interface language.
@riverpod
Future<List<CityOut>> cities(Ref ref) async =>
    (await ref.watch(campusApiProvider).university.listCities()).items;

/// Dormitories of the city [cityId], by name.
@riverpod
Future<List<CityPlaceOut>> dormitories(Ref ref, String cityId) async =>
    (await ref
            .watch(campusApiProvider)
            .university
            .listDormitories(cityId: cityId))
        .items;

/// Faculties of the city [cityId], by name.
@riverpod
Future<List<CityPlaceOut>> faculties(Ref ref, String cityId) async =>
    (await ref
            .watch(campusApiProvider)
            .university
            .listFaculties(cityId: cityId))
        .items;

/// Whether accounts of [type] give a course: students do, employees not.
bool hasCourse(UserOutputAccountType type) =>
    type == UserOutputAccountType.student;

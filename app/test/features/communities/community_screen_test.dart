import 'package:campus/src/core/api/api_client.dart';
import 'package:campus/src/core/l10n/l10n.dart';
import 'package:campus/src/features/communities/community_screens.dart';
import 'package:campus/src/features/complaints/presentation/complaint_labels.dart';
import 'package:campus/src/features/profile/application/my_profile.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

class _Viewer extends MyProfile {
  @override
  Future<UserOutput?> build() async =>
      UserOutput.fromJson({...userJson, ...filledProfileJson});
}

void main() {
  test('community reports have a localized target label', () {
    expect(
      complaintTargetLabel(
        lookupAppLocalizations(const Locale('en')),
        ComplaintTargetType.publication,
      ),
      'Community post',
    );
  });

  testWidgets('a frozen club still shows posts and disables publication', (
    tester,
  ) async {
    final adapter = FakeHttpAdapter()
      ..reply(200, {
        'id': 'club',
        'kind': 'club',
        'name': 'Robotics',
        'description': 'Build robots together',
        'area_id': null,
        'owner_id': null,
        'transfer_to_id': null,
        'frozen': true,
        'can_publish': false,
        'can_temporarily_hide': false,
        'cover': null,
      })
      ..reply(200, {
        'items': [
          {
            'id': 'post',
            'page_id': 'club',
            'page_name': 'Robotics',
            'body': 'Lab open tomorrow',
            'photos': <Object?>[],
            'status': 'published',
            'hide_source': null,
            'created_at': '2026-12-01T12:00:00Z',
            'edited_at': null,
            'pinned_until': null,
            'closed': false,
            'can_edit': false,
          },
        ],
      });
    final dio = Dio(BaseOptions(baseUrl: 'https://campus.test'))
      ..httpClientAdapter = adapter;
    addTearDown(dio.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          campusApiProvider.overrideWithValue(CampusApi(dio)),
          myProfileProvider.overrideWith(_Viewer.new),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CommunityScreen(id: 'club'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Robotics'), findsWidgets);
    expect(find.text('Frozen'), findsOneWidget);
    expect(find.text('Lab open tomorrow'), findsOneWidget);
    expect(find.text('New post'), findsNothing);
  });
}

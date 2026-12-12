import '../../../core/api/api_client.dart';

/// Local-only handoff from a rejected assistant proposal to a fresh editor.
class AssistantListingSeed {
  const AssistantListingSeed(this.actionId, this.preview);

  final String actionId;
  final AssistantListingPreview preview;

  String get path => route(preview.kind, actionId);

  static String route(String kind, String id) => Uri(
    path: '/$kind/new',
    queryParameters: {'assistantDraft': id},
  ).toString();

  static String? idFrom(Uri uri) {
    final value = uri.queryParameters['assistantDraft'];
    return value != null &&
            RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
                .hasMatch(value)
        ? value
        : null;
  }

  static AssistantListingPreview? previewFrom(
    Uri uri,
    Object? extra,
    String kind,
  ) => switch (extra) {
    AssistantListingSeed(:final actionId, :final preview)
        when actionId == idFrom(uri) && preview.kind == kind =>
      preview,
    _ => null,
  };

  static String? entryFor(String kind, String? id) =>
      id == null ? null : '$kind/assistant/$id';

  static Map<String, Object?> form(AssistantListingPreview? value) {
    if (value == null) return const {};
    final deadline = value.deadline;
    final minutes = value.pointsDurationMinutes;
    return {
      'title': value.title,
      'description': value.description,
      'scope': value.visibility,
      'audience': value.audience,
      'categoryId': value.categoryId,
      if (value.kind == 'help') ...{
        'location': value.helpLocation,
        if (deadline != null) 'deadline': deadline.toIso8601String(),
        'paid': minutes != null,
        'pointsDuration': minutes?.toString(),
      } else if (deadline != null)
        'foodLifetime': deadline
            .difference(DateTime.now())
            .inMinutes
            .toString(),
    };
  }
}

String reputationPath(String userId) => '/api/v1/users/$userId/reputation';

Map<String, Object?> reputationJson(
  String userId, {
  num? rating,
  int completed = 12,
}) => {
  'user_id': userId,
  'rating_state': rating == null ? 'few_reviews' : 'rated',
  'rating': rating,
  'rating_count': rating == null ? 3 : 4,
  'completed_interactions': completed,
  'no_shows': 1,
  'cancelled_after_acceptance': 2,
  'late_cancellations': 3,
  'tags': [
    {'tag': 'punctual', 'count': 4},
  ],
};

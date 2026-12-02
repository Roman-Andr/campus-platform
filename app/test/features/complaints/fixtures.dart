const complaintJson = {
  'id': 'complaint-1',
  'case_id': 'case-1',
  'target_type': 'message',
  'target_id': 'message-1',
  'reason_id': 'reason-1',
  'reason_code': 'spam',
  'rules_clause': '2.1',
  'comment': null,
  'status': 'open',
  'message_ids': ['message-1', 'message-2'],
  'created_at': '2026-11-16T00:30:00Z',
  'reviewed_at': null,
};

const complaintReasonsJson = {
  'items': [
    {
      'id': 'reason-1',
      'code': 'spam',
      'name': 'Spam',
      'rules_version': 1,
      'rules_clause': '2.1',
    },
    {
      'id': '',
      'code': 'broken',
      'name': 'Malformed reason',
      'rules_version': 1,
      'rules_clause': '2.1',
    },
  ],
};

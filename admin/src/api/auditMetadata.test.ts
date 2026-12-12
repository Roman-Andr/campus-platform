import { auditMetadata } from './auditMetadata.ts';

const area = '5f3a7d65-0e2e-4a02-b14f-513ab9f7a0b2';
const target = '42E3A9B6-CFA4-40F0-A85B-9D3FA7CF3E58';

it('keeps the display order and the original values, including false and zero', () => {
  const confirmed = '2026-12-12T14:29:00+03:00';
  const expires = '2026-12-12T15:29:00Z';

  expect(
    auditMetadata({
      expires_at: expires,
      target_id: target,
      version: 0,
      confirmed_at: confirmed,
      status: 'pending_review',
      required: true,
      visible_to: 'private',
      area_id: area,
      active: false,
      source: 'panel',
      complaints: 1,
    }),
  ).toEqual([
    ['area_id', area],
    ['target_id', target],
    ['source', 'panel'],
    ['status', 'pending_review'],
    ['active', false],
    ['required', true],
    ['complaints', 1],
    ['version', 0],
    ['confirmed_at', { dateTime: confirmed, date: new Date('2026-12-12T11:29:00Z') }],
    ['expires_at', { dateTime: expires, date: new Date(expires) }],
  ]);
});

it('omits private payloads and malformed allowlisted values', () => {
  expect(
    auditMetadata({
      reason: 'private reason',
      request_id: area,
      actor_id: target,
      details: { status: 'private', expires_at: '2026-12-12T15:29:00Z' },
      area_id: '123',
      target_id: null,
      source: 'Panel',
      status: 'private: note',
      active: 'false',
      restored: 0,
      complaints: 1.5,
      version: Number.MAX_SAFE_INTEGER + 1,
      message_count: Number.NaN,
      confirmed_at: '2026-12-12T14:29:00',
      expires_at: 'not-a-dateZ',
    }),
  ).toEqual([]);
});

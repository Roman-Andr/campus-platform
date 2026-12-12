import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { AdminContext } from 'react-admin';
import { auditDateFormat, type AuditRecord } from '../api/audit';
import { i18nProvider } from '../i18n';
import { en } from '../i18n/en';
import { AuditRecordDialog } from './AuditRecordDialog';

vi.mock('../providers', () => ({ httpClient: vi.fn() }));

test('renders only known audit metadata in display order and closes on request', async () => {
  await i18nProvider.changeLocale('en');
  const words = en.app.audit;
  const area = '5f3a7d65-0e2e-4a02-b14f-513ab9f7a0b2';
  const confirmed = '2026-12-12T14:29:00+03:00';
  const record: AuditRecord = {
    id: '42e3a9b6-cfa4-40f0-a85b-9d3fa7cf3e58',
    occurred_at: '2026-12-12T10:00:00Z',
    actor_id: null,
    action: 'update',
    object_type: 'area',
    object_id: null,
    reason: 'Private decision reason',
    own_case: false,
    participant_ids: [],
    request_id: 'private-request-token',
    before: { reason: 'Private prior reason', status: 'bad: memo' },
    after: {
      confirmed_at: confirmed,
      version: 0,
      active: false,
      status: 'approved',
      area_id: area,
    },
    details: { message_count: 1.5, diagnostic: 'Private diagnostics' },
  };
  const onClose = vi.fn();
  render(
    <AdminContext i18nProvider={i18nProvider}>
      <AuditRecordDialog record={record} locale="en" onClose={onClose} />
    </AdminContext>,
  );

  const dialog = within(screen.getByRole('dialog', { name: words.record }));
  expect(dialog.getByRole('heading', { name: words.field.after })).toBeInTheDocument();
  expect(dialog.queryByRole('heading', { name: words.field.before })).not.toBeInTheDocument();
  expect(dialog.queryByRole('heading', { name: words.field.details })).not.toBeInTheDocument();
  expect(
    dialog
      .getAllByRole('term')
      .slice(-5)
      .map((element) => element.textContent),
  ).toEqual([
    words.field.area_id,
    words.field.status,
    words.field.active,
    words.field.version,
    words.field.confirmed_at,
  ]);
  expect(dialog.getByText(area)).toBeInTheDocument();
  expect(dialog.getByText('approved')).toBeInTheDocument();
  expect(dialog.getAllByText(words.no)).toHaveLength(2);
  expect(dialog.getByText('0')).toBeInTheDocument();
  expect(dialog.getByText(auditDateFormat('en').format(new Date(confirmed)))).toHaveAttribute(
    'datetime',
    confirmed,
  );
  expect(dialog.queryByText(/Private |private-request-token|bad: memo/)).not.toBeInTheDocument();

  await userEvent.setup().click(dialog.getByRole('button', { name: 'Close' }));
  expect(onClose).toHaveBeenCalledOnce();
});

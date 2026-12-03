import { Box, Button, Dialog, DialogActions, DialogContent, DialogTitle } from '@mui/material';
import { type ReactNode } from 'react';
import { useTranslate } from 'react-admin';
import { auditDateFormat, auditUuid, type AuditRecord } from '../api/audit';

const metadataIds = [
  'area_id',
  'case_id',
  'decision_id',
  'dormitory_id',
  'faculty_id',
  'first_message_id',
  'interaction_id',
  'last_message_id',
  'listing_id',
  'rules_document_id',
  'target_id',
] as const;
const metadataCodes = [
  'action',
  'channel',
  'document_type',
  'kind',
  'outcome',
  'role',
  'source',
  'state',
  'status',
  'target',
  'target_type',
] as const;
const metadataFlags = [
  'active',
  'enrolled',
  'hidden',
  'required',
  'restored',
  'temporary',
] as const;
const metadataCounts = ['complaints', 'message_count', 'revoked_sessions', 'version'] as const;
const metadataDates = ['confirmed_at', 'ends_at', 'expires_at'] as const;

type DisplayField = [label: string, value: ReactNode];

function AuditFields({ fields }: { fields: DisplayField[] }) {
  return (
    <Box component="dl" sx={{ display: 'grid', gap: 1, gridTemplateColumns: 'auto 1fr' }}>
      {fields.map(([label, value]) => (
        <Box key={label} sx={{ display: 'contents' }}>
          <Box component="dt" sx={{ fontWeight: 600 }}>
            {label}
          </Box>
          <Box component="dd" sx={{ m: 0, overflowWrap: 'anywhere' }}>
            {value}
          </Box>
        </Box>
      ))}
    </Box>
  );
}

export function AuditRecordDialog({
  record,
  locale,
  onClose,
}: {
  record: AuditRecord;
  locale: string;
  onClose: () => void;
}) {
  const t = useTranslate();
  const dateFormat = auditDateFormat(locale);
  const field = (name: string) => t(`app.audit.field.${name}`);
  const yesNo = (value: boolean) => t(value ? 'app.audit.yes' : 'app.audit.no');
  const missing = t('app.audit.missing');
  const requestId = record.request_id;
  const fields: DisplayField[] = [
    [field('id'), record.id],
    [
      field('occurred_at'),
      <time dateTime={record.occurred_at}>{dateFormat.format(new Date(record.occurred_at))}</time>,
    ],
    [field('actor_id'), record.actor_id ?? t('app.audit.system')],
    [field('action'), record.action],
    [field('object_type'), record.object_type],
    [field('object_id'), record.object_id ?? missing],
    [field('own_case'), yesNo(record.own_case)],
    [field('participant_ids'), record.participant_ids.join(', ') || missing],
    [
      field('request_id'),
      requestId && (auditUuid.test(requestId) || /^[a-f0-9]{32}$/i.test(requestId))
        ? requestId
        : missing,
    ],
  ];

  // Only present known, structured audit metadata. Free-text reasons and
  // arbitrary payload fields may contain material copied from a private case.
  const displayMetadata = (data: Record<string, unknown>): DisplayField[] => {
    const result: DisplayField[] = [];
    for (const key of metadataIds) {
      const value = data[key];
      if (typeof value === 'string' && auditUuid.test(value)) result.push([field(key), value]);
    }
    for (const key of metadataCodes) {
      const value = data[key];
      if (typeof value === 'string' && /^[a-z][a-z_]*$/.test(value))
        result.push([field(key), value]);
    }
    for (const key of metadataFlags) {
      const value = data[key];
      if (typeof value === 'boolean') result.push([field(key), yesNo(value)]);
    }
    for (const key of metadataCounts) {
      const value = data[key];
      if (typeof value === 'number' && Number.isSafeInteger(value))
        result.push([field(key), value]);
    }
    for (const key of metadataDates) {
      const value = data[key];
      if (typeof value === 'string' && /(?:Z|[+-]\d{2}:\d{2})$/.test(value)) {
        const date = new Date(value);
        if (Number.isFinite(date.getTime())) {
          result.push([field(key), <time dateTime={value}>{dateFormat.format(date)}</time>]);
        }
      }
    }
    return result;
  };

  return (
    <Dialog open onClose={onClose} fullWidth maxWidth="sm" aria-labelledby="audit-record-title">
      <DialogTitle id="audit-record-title">{t('app.audit.record')}</DialogTitle>
      <DialogContent dividers>
        <AuditFields fields={fields} />
        {(['before', 'after', 'details'] as const).map((section) => {
          const metadata = displayMetadata(record[section] ?? {});
          return (
            metadata.length > 0 && (
              <Box component="section" key={section}>
                <Box component="h3" sx={{ fontSize: '1rem' }}>
                  {field(section)}
                </Box>
                <AuditFields fields={metadata} />
              </Box>
            )
          );
        })}
      </DialogContent>
      <DialogActions>
        <Button onClick={onClose}>{t('ra.action.close')}</Button>
      </DialogActions>
    </Dialog>
  );
}

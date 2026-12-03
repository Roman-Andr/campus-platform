import { Typography } from '@mui/material';
import type { ReactNode } from 'react';
import { useLocaleState, useTranslate } from 'react-admin';
import { auditDateFormat } from '../../api/audit';

export function CaseTime({ iso }: { iso?: string | null }) {
  const [locale] = useLocaleState();
  if (!iso) return '—';
  return <time dateTime={iso}>{auditDateFormat(locale).format(new Date(iso))} (UTC)</time>;
}

export function Value({ value }: { value?: string | null }) {
  const t = useTranslate();
  return value ? t(`app.queue.values.${value}`, { _: value }) : '—';
}

export function Field({ name, children }: { name: string; children?: ReactNode }) {
  const t = useTranslate();
  return (
    <Typography component="div" sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
      <Typography component="strong">{t(`app.queue.${name}`)} · </Typography>
      {children ?? '—'}
    </Typography>
  );
}

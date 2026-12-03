import { Alert, Button, Paper, Stack, Typography } from '@mui/material';
import type { ReactNode } from 'react';
import { HttpError, usePermissions, useTranslate } from 'react-admin';
import { isProblemDetails } from '../../providers/problemDetails';

export function AdministratorOnly({ children }: { children: ReactNode }) {
  const t = useTranslate();
  const { permissions, isPending, error } = usePermissions<string[]>();
  if (isPending) return <Typography>{t('ra.message.loading')}</Typography>;
  if (error) return <RequestError error={error} />;
  if (!permissions?.includes('administrator'))
    return <Alert severity="error">{t('app.moderation.forbidden')}</Alert>;
  return children;
}

export function RequestError({ error }: { error: unknown }) {
  const t = useTranslate();
  if (!error) return null;
  const problem = error instanceof HttpError && isProblemDetails(error.body) ? error.body : null;
  const message = problem ? (problem.detail ?? problem.title) : t('app.moderation.failed');
  return (
    <Alert severity="error">
      {message}
      {Object.values(problem?.errors ?? {}).map((field, index) => (
        <Typography key={index} variant="body2">
          {typeof field === 'string' ? field : field.detail}
        </Typography>
      ))}
    </Alert>
  );
}

export function LoadMore({ load, pending }: { load: () => void; pending: boolean }) {
  const t = useTranslate();
  return (
    <Button onClick={load} disabled={pending}>
      {t('app.moderation.more')}
    </Button>
  );
}

export function BilingualPreview({ ru, en }: { ru: string; en: string }) {
  const t = useTranslate();
  return (
    <Stack direction={{ xs: 'column', md: 'row' }} spacing={2}>
      {(
        [
          ['ru', ru],
          ['en', en],
        ] as const
      ).map(([lang, text]) => (
        <Stack component={Paper} variant="outlined" key={lang} sx={{ minWidth: 0, flex: 1, p: 2 }}>
          <Typography variant="subtitle2">{t(`app.moderation.${lang}`)}</Typography>
          <Typography lang={lang} sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
            {text}
          </Typography>
        </Stack>
      ))}
    </Stack>
  );
}

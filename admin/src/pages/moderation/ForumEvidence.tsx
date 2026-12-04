import { Button, LinearProgress, Stack, TextField, Typography } from '@mui/material';
import { useQuery } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { HttpError, useTranslate } from 'react-admin';
import { forumEvidence, removeForumContent } from '../../api/forum';
import { CaseTime } from './caseFields';
import { RequestError } from './shared';
import { useIdempotentMutation } from './useIdempotentMutation';

export function ForumEvidence({
  caseId,
  allowDelete,
  fallback,
}: {
  caseId: string;
  allowDelete: boolean;
  fallback?: ReactNode;
}) {
  const t = useTranslate();
  const [reason, setReason] = useState('');
  const query = useQuery({
    queryKey: ['forum-evidence', caseId],
    queryFn: ({ signal }) => forumEvidence(caseId, signal),
    gcTime: 0,
    retry: false,
  });
  const remove = useIdempotentMutation(
    (reason: string, key) => removeForumContent(caseId, reason, key),
    () => void query.refetch(),
  );
  if (query.isPending) return <LinearProgress />;
  if (query.error instanceof HttpError && query.error.status === 404 && fallback) return fallback;
  if (query.isError) return <RequestError error={query.error} />;
  const { body, title, versions, status } = query.data;
  return (
    <Stack spacing={1}>
      {title && <Typography variant="subtitle1">{title}</Typography>}
      <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{body}</Typography>
      {versions.map((version, index) => (
        <Stack key={`${version.replaced_at}:${String(index)}`} spacing={1} sx={{ pl: 2 }}>
          <Typography variant="caption">
            <CaseTime iso={version.replaced_at} />
          </Typography>
          {version.title && <Typography variant="subtitle2">{version.title}</Typography>}
          <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
            {version.body}
          </Typography>
        </Stack>
      ))}
      <RequestError error={remove.error} />
      {allowDelete && status !== 'deleted' && (
        <Stack
          component="form"
          spacing={1}
          onSubmit={(event) => {
            event.preventDefault();
            if (reason.trim()) remove.submit(reason.trim());
          }}
        >
          <TextField
            label={t('app.communities.postDeleteReason')}
            value={reason}
            onChange={(event) => {
              setReason(event.target.value);
            }}
            required
          />
          <Button type="submit" color="error" disabled={remove.isPending || !reason.trim()}>
            {t('ra.action.delete')}
          </Button>
        </Stack>
      )}
    </Stack>
  );
}

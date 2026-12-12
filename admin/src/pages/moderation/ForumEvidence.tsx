import { Button, LinearProgress, Stack, TextField, Typography } from '@mui/material';
import { useState, type ReactNode } from 'react';
import { HttpError, useTranslate } from 'react-admin';
import { forumEvidence, removeForumContent } from '../../api/forum';
import { EvidenceText, EvidenceHistory } from './EvidenceContent';
import { useEvidenceQuery } from './evidenceQuery';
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
  const query = useEvidenceQuery(['forum-evidence', caseId], (signal) =>
    forumEvidence(caseId, signal),
  );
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
      <EvidenceText>{body}</EvidenceText>
      <EvidenceHistory versions={versions} title={(version) => version.title} />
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

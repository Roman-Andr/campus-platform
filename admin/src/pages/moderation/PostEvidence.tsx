import { Button, LinearProgress, Stack, Typography } from '@mui/material';
import { useMutation, useQuery } from '@tanstack/react-query';
import { useTranslate } from 'react-admin';
import { moderatePostDelete, postEvidence } from '../../api/communities';
import { CaseTime } from './caseFields';
import { RequestError } from './shared';

export function PostEvidence({ id, allowDelete }: { id: string; allowDelete: boolean }) {
  const t = useTranslate();
  const query = useQuery({
    queryKey: ['post-evidence', id],
    queryFn: ({ signal }) => postEvidence(id, signal),
    gcTime: 0,
    retry: false,
  });
  const remove = useMutation({
    mutationFn: (reason: string) => moderatePostDelete(id, reason),
    onSuccess: () => void query.refetch(),
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;
  const { post, versions } = query.data;
  return (
    <Stack spacing={1}>
      <Typography variant="subtitle1">{post.page_name}</Typography>
      <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{post.body}</Typography>
      {post.photos.map((photo) => (
        <img
          key={photo.id}
          src={photo.preview_url}
          alt={t('app.queue.photo')}
          style={{ maxWidth: '100%' }}
        />
      ))}
      {versions.map((version, index) => (
        <Stack key={`${version.replaced_at}:${String(index)}`} spacing={1} sx={{ pl: 2 }}>
          <Typography variant="caption">
            <CaseTime iso={version.replaced_at} />
          </Typography>
          <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
            {version.body}
          </Typography>
          {version.photos.map((photo) => (
            <img
              key={photo.id}
              src={photo.preview_url}
              alt={t('app.queue.photo')}
              style={{ maxWidth: '100%' }}
            />
          ))}
        </Stack>
      ))}
      <RequestError error={remove.error} />
      {allowDelete && post.status !== 'deleted' && (
        <Button
          color="error"
          disabled={remove.isPending}
          onClick={() => {
            const reason = window.prompt(t('app.communities.postDeleteReason'))?.trim();
            if (reason) remove.mutate(reason);
          }}
        >
          {t('ra.action.delete')}
        </Button>
      )}
    </Stack>
  );
}

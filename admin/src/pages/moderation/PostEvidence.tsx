import { Button, LinearProgress, Stack, Typography } from '@mui/material';
import { useMutation } from '@tanstack/react-query';
import { useTranslate } from 'react-admin';
import { moderatePostDelete, postEvidence } from '../../api/communities';
import { EvidenceText, EvidenceHistory } from './EvidenceContent';
import { useEvidenceQuery } from './evidenceQuery';
import { RequestError } from './shared';

export function PostEvidence({ id, allowDelete }: { id: string; allowDelete: boolean }) {
  const t = useTranslate();
  const query = useEvidenceQuery(['post-evidence', id], (signal) => postEvidence(id, signal));
  const remove = useMutation({
    mutationFn: (reason: string) => moderatePostDelete(id, reason),
    onSuccess: () => void query.refetch(),
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;
  const { post, versions } = query.data;
  const previews = (photos: typeof post.photos) =>
    photos.map((photo) => (
      <img
        key={photo.id}
        src={photo.preview_url}
        alt={t('app.queue.photo')}
        style={{ maxWidth: '100%' }}
      />
    ));
  return (
    <Stack spacing={1}>
      <Typography variant="subtitle1">{post.page_name}</Typography>
      <EvidenceText>{post.body}</EvidenceText>
      {previews(post.photos)}
      <EvidenceHistory versions={versions} attachments={(version) => previews(version.photos)} />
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

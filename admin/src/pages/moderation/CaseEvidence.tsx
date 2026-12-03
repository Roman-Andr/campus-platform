import { Button, LinearProgress, Paper, Stack, Typography } from '@mui/material';
import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { useTranslate } from 'react-admin';
import {
  read,
  readPhoto,
  type ComplaintMessage,
  type DisputeMessage,
  type Page,
  type Photo,
} from '../../api/moderationQueue';
import { CaseTime } from './caseFields';
import { LoadMore, RequestError } from './shared';

export function EvidenceToggle({ label, children }: { label: string; children: ReactNode }) {
  const t = useTranslate();
  const [open, setOpen] = useState(false);
  return (
    <Stack spacing={1} sx={{ alignItems: 'flex-start' }}>
      <Button
        onClick={() => {
          setOpen(!open);
        }}
        aria-expanded={open}
      >
        {open ? t('app.queue.hide', { label }) : label}
      </Button>
      {open && children}
    </Stack>
  );
}

function EvidencePhoto({ path }: { path: string }) {
  const t = useTranslate();
  const query = useQuery({
    queryKey: ['moderation-evidence-photo', path],
    queryFn: ({ signal }) => readPhoto(path, signal),
    gcTime: 0,
    retry: false,
  });
  const image = useRef<HTMLImageElement>(null);
  useEffect(() => {
    if (!query.data || query.isError || !image.current) return;
    const preview = URL.createObjectURL(query.data);
    image.current.src = preview;
    return () => {
      URL.revokeObjectURL(preview);
    };
  }, [query.data, query.isError]);

  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;
  return <img ref={image} alt={t('app.queue.photo')} style={{ maxWidth: '100%' }} />;
}

function MessagePhotos({ path }: { path: string }) {
  const t = useTranslate();
  const query = useQuery({
    queryKey: ['moderation-message', path],
    queryFn: ({ signal }) => read<{ photo_ids: string[] }>(path, signal),
    gcTime: 0,
    retry: false,
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;

  return query.data.photo_ids.length ? (
    <Stack spacing={1}>
      {query.data.photo_ids.map((id, index) => (
        <EvidenceToggle key={id} label={t('app.queue.photoNumber', { number: index + 1 })}>
          <EvidencePhoto path={`${path}/photos/${encodeURIComponent(id)}`} />
        </EvidenceToggle>
      ))}
    </Stack>
  ) : (
    <Typography>{t('app.queue.noPhotos')}</Typography>
  );
}

function Message({
  sender,
  date,
  text,
  path,
}: {
  sender: string;
  date: string;
  text: string;
  path: string;
}) {
  const t = useTranslate();
  return (
    <Stack component={Paper} variant="outlined" spacing={1} sx={{ p: 1.5 }}>
      <Typography variant="body2">
        {sender} · <CaseTime iso={date} />
      </Typography>
      <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{text}</Typography>
      <EvidenceToggle label={t('app.queue.photos')}>
        <MessagePhotos path={path} />
      </EvidenceToggle>
    </Stack>
  );
}

export function ComplaintMessages({ path }: { path: string }) {
  const t = useTranslate();
  const query = useQuery({
    queryKey: ['moderation-complaint-messages', path],
    queryFn: ({ signal }) => read<{ items: ComplaintMessage[] }>(path, signal),
    gcTime: 0,
    retry: false,
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;

  return (
    <Stack spacing={1} sx={{ width: '100%' }}>
      {!query.data.items.length && <Typography>{t('app.queue.noMessages')}</Typography>}
      {query.data.items.map((item) => (
        <Message
          key={item.message_id}
          sender={item.sender_id}
          date={item.message_created_at}
          text={item.text}
          path={`${path}/${item.chat_id}/${item.message_id}`}
        />
      ))}
    </Stack>
  );
}

export function DisputeChat({ path }: { path: string }) {
  const t = useTranslate();
  const query = useInfiniteQuery({
    queryKey: ['moderation-dispute-chat', path],
    initialPageParam: '',
    queryFn: ({ pageParam, signal }) =>
      read<Page<DisputeMessage>>(
        pageParam ? `${path}?cursor=${encodeURIComponent(pageParam)}` : path,
        signal,
      ),
    getNextPageParam: (page) => page.next_page ?? undefined,
    gcTime: 0,
    retry: false,
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) {
    return (
      <Stack spacing={1}>
        <RequestError error={query.error} />
        <Button onClick={() => void query.refetch()}>{t('app.queue.retry')}</Button>
      </Stack>
    );
  }
  const messages = query.data.pages.flatMap((page) => page.items);
  return (
    <Stack spacing={1} sx={{ width: '100%' }}>
      {!messages.length && <Typography>{t('app.queue.noMessages')}</Typography>}
      {messages.map((item) => (
        <Message
          key={item.id}
          sender={item.sender_id}
          date={item.created_at}
          text={item.text}
          path={`${path}/${item.chat_id}/${item.id}`}
        />
      ))}
      {query.hasNextPage && (
        <LoadMore load={() => void query.fetchNextPage()} pending={query.isFetching} />
      )}
    </Stack>
  );
}

export function DisputePhoto({ path }: { path: string }) {
  const t = useTranslate();
  const query = useQuery({
    queryKey: ['moderation-case-photo', path],
    queryFn: ({ signal }) => read<Photo>(path, signal),
    gcTime: 0,
    retry: false,
  });
  if (query.isPending) return <LinearProgress />;
  if (query.isError) return <RequestError error={query.error} />;
  return (
    <Stack spacing={1}>
      <img
        alt={t('app.queue.photo')}
        src={query.data.preview_url}
        referrerPolicy="no-referrer"
        style={{ maxWidth: '100%' }}
      />
      <Button component="a" href={query.data.url} target="_blank" rel="noreferrer">
        {t('app.queue.fullPhoto')}
      </Button>
      <Typography variant="caption">
        {t('app.queue.photoExpires')} · <CaseTime iso={query.data.expires_at} />
      </Typography>
      <Button onClick={() => void query.refetch()}>{t('app.queue.renewPhoto')}</Button>
    </Stack>
  );
}

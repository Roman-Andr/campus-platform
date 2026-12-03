import { Alert, Button, List, ListItem, Stack, Typography } from '@mui/material';
import { useInfiniteQuery, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import { Title, useLocaleState, useNotify, useTranslate } from 'react-admin';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { getCities } from '../../api/affiliations';
import { getAnnouncement, getAnnouncements } from '../../api/announcements';
import { AdministratorOnly, LoadMore, RequestError } from '../moderation/shared';
import { AnnouncementForm } from './AnnouncementForm';

const path = '/announcements';
const listKey = ['administrative-announcements'] as const;

export function AnnouncementsPage() {
  const t = useTranslate();
  const { announcementId } = useParams();
  return (
    <AdministratorOnly>
      <Stack spacing={3} sx={{ maxWidth: 1080, py: 2 }}>
        <Title title="app.announcements.title" />
        <Typography variant="h5" component="h1">
          {t('app.announcements.title')}
        </Typography>
        {announcementId ? <Editor key={announcementId} id={announcementId} /> : <History />}
      </Stack>
    </AdministratorOnly>
  );
}

function History() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const history = useInfiniteQuery({
    queryKey: listKey,
    initialPageParam: null as string | null,
    queryFn: ({ pageParam, signal }) => getAnnouncements(pageParam, signal),
    getNextPageParam: (page) => page.next_page ?? undefined,
  });
  const cities = useQuery({
    queryKey: ['announcement-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
  });
  const items = history.data?.pages.flatMap((page) => page.items);
  const cityNames = new Map(cities.data?.items.map((city) => [city.id, city.name]));
  return (
    <>
      <Button component={Link} to={`${path}/new`} variant="contained" sx={{ alignSelf: 'start' }}>
        {t('app.announcements.new')}
      </Button>
      <RequestError error={history.error ?? cities.error} />
      {(history.isPending || cities.isPending) && (
        <Typography>{t('ra.message.loading')}</Typography>
      )}
      {items?.length === 0 && <Typography>{t('app.announcements.empty')}</Typography>}
      <List disablePadding>
        {items?.map((item) => (
          <ListItem key={item.id} divider disableGutters>
            <Stack spacing={0.5} sx={{ overflowWrap: 'anywhere' }}>
              <Typography component={Link} to={`${path}/${item.id}`} color="primary">
                {item.title}
              </Typography>
              <Typography variant="body2">
                {item.visibility === 'city'
                  ? (cityNames.get(item.city_id) ?? t('app.announcements.city'))
                  : t('app.announcements.university')}
                {' · '}
                {t('app.announcements.publishedAt', {
                  date: formatAnnouncementDate(item.created_at, locale, item.city_timezone),
                })}
              </Typography>
              <PinStatus deadline={item.pinned_until} zone={item.city_timezone} />
            </Stack>
          </ListItem>
        ))}
      </List>
      {history.hasNextPage && (
        <LoadMore load={() => void history.fetchNextPage()} pending={history.isFetchingNextPage} />
      )}
    </>
  );
}

function Editor({ id }: { id: string }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [formRevision, setFormRevision] = useState(0);
  const notify = useNotify();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const isNew = id === 'new';
  const detail = useQuery({
    queryKey: [...listKey, id],
    queryFn: ({ signal }) => getAnnouncement(id, signal),
    enabled: !isNew,
  });
  const cities = useQuery({
    queryKey: ['announcement-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
  });
  const reload = async () => {
    const result = await detail.refetch();
    if (result.isSuccess) setFormRevision((revision) => revision + 1);
  };
  return (
    <>
      <Button component={Link} to={path} sx={{ alignSelf: 'start' }}>
        {t('app.announcements.back')}
      </Button>
      <RequestError error={detail.error ?? cities.error} />
      {(!isNew && detail.isPending) || cities.isPending ? (
        <Typography>{t('ra.message.loading')}</Typography>
      ) : null}
      {(isNew || detail.data) && cities.data && (
        <>
          {detail.data && (
            <PinStatus deadline={detail.data.pinned_until} zone={detail.data.city_timezone} />
          )}
          {cities.data.items.length === 0 && (
            <Alert severity="warning">{t('app.announcements.noCities')}</Alert>
          )}
          <AnnouncementForm
            key={formRevision}
            record={detail.data}
            cities={cities.data.items}
            reloading={detail.isFetching}
            reload={() => void reload()}
            saved={() => {
              void queryClient.invalidateQueries({ queryKey: listKey });
              notify(t('app.announcements.saved'), { type: 'success' });
              void navigate(path);
            }}
          />
        </>
      )}
    </>
  );
}

function PinStatus({ deadline, zone }: { deadline?: string | null; zone: string }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [now, setNow] = useState(Date.now);
  const expiresAt = deadline ? Date.parse(deadline) : 0;
  useEffect(() => {
    if (expiresAt <= now) return;
    const remaining = expiresAt - Date.now();
    const timer = window.setTimeout(
      () => {
        setNow(Date.now());
      },
      Math.min(remaining, 2_147_483_647),
    );
    return () => {
      window.clearTimeout(timer);
    };
  }, [expiresAt, now]);
  return (
    <Typography variant="body2">
      {deadline
        ? t(expiresAt > now ? 'app.announcements.pinned' : 'app.announcements.expired', {
            date: formatAnnouncementDate(deadline, locale, zone),
          })
        : t('app.announcements.unpinned')}
    </Typography>
  );
}

function formatAnnouncementDate(instant: string, locale: string, timeZone: string) {
  return `${new Intl.DateTimeFormat(locale, {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone,
  }).format(new Date(instant))} (${timeZone})`;
}

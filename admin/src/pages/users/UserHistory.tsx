import { useQuery } from '@tanstack/react-query';
import { Button, List, ListItem, ListItemText, Stack, Typography } from '@mui/material';
import { useState } from 'react';
import { useLocaleState, useTranslate } from 'react-admin';
import { getUserHistory, type UserCard, type UserHistory as HistoryKind } from '../../api/users';
import { RequestError } from '../moderation/shared';

interface HistoryRow {
  id: string;
  title: string;
  details: (string | false | null | undefined)[];
}

export function UserHistory<K extends HistoryKind>({
  id,
  kind,
  firstPage,
  describe,
}: {
  id: string;
  kind: K;
  firstPage: UserCard[K];
  describe: (item: UserCard[K]['items'][number]) => HistoryRow;
}) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [cursors, setCursors] = useState<string[]>([]);
  const cursor = cursors.at(-1) ?? '';
  const query = useQuery({
    queryKey: ['admin-user-history', id, kind, locale, cursor],
    queryFn: ({ signal }) => getUserHistory(id, kind, cursor, signal),
    enabled: Boolean(cursor),
    retry: false,
  });
  const page = cursor ? query.data : firstPage;
  const next = page?.next_page;
  return (
    <Stack spacing={1}>
      <Typography variant="h6" component="h2">
        {t(`app.users.${kind}`)}
      </Typography>
      {cursor && query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {cursor && <RequestError error={query.error} />}
      {page &&
        !query.error &&
        (page.items.length === 0 ? (
          <Typography>{t('app.users.noHistory')}</Typography>
        ) : (
          <List disablePadding>
            {page.items.map((item) => {
              const { id: rowId, title, details } = describe(item);
              return (
                <ListItem key={rowId} divider>
                  <ListItemText primary={title} secondary={details.filter(Boolean).join(' · ')} />
                </ListItem>
              );
            })}
          </List>
        ))}
      {(cursor || next) && (
        <Stack direction="row" spacing={1}>
          <Button
            disabled={!cursor}
            onClick={() => {
              setCursors(cursors.slice(0, -1));
            }}
          >
            {t('ra.navigation.previous')}
          </Button>
          <Button
            disabled={!next || query.isFetching || Boolean(query.error)}
            onClick={() => {
              if (next) setCursors([...cursors, next]);
            }}
          >
            {t('ra.navigation.next')}
          </Button>
        </Stack>
      )}
    </Stack>
  );
}

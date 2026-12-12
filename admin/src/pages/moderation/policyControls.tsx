import { List, Typography } from '@mui/material';
import type { ReactNode } from 'react';
import { useTranslate } from 'react-admin';
import { LoadMore, RequestError } from './shared';

interface PolicyPageStateQuery {
  error: unknown;
  isPending: boolean;
  isFetching: boolean;
  hasNextPage: boolean;
  fetchNextPage: () => Promise<unknown>;
}

export function PolicyPageState({
  query,
  children,
}: {
  query: PolicyPageStateQuery;
  children?: ReactNode;
}) {
  const t = useTranslate();
  return (
    <>
      <RequestError error={query.error} />
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {children}
      {query.hasNextPage && (
        <LoadMore pending={query.isFetching} load={() => void query.fetchNextPage()} />
      )}
    </>
  );
}

export function PolicyList<Item>({
  query,
  empty,
  renderItem,
}: {
  query: PolicyPageStateQuery & { data?: { pages: { items: Item[] }[] } };
  empty: string;
  renderItem: (item: Item) => ReactNode;
}) {
  const items = query.data?.pages.flatMap((page) => page.items);
  return (
    <PolicyPageState query={query}>
      {items?.length === 0 && <Typography>{empty}</Typography>}
      {items && <List disablePadding>{items.map(renderItem)}</List>}
    </PolicyPageState>
  );
}

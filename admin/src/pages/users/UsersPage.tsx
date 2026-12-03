import { useInfiniteQuery } from '@tanstack/react-query';
import {
  Button,
  Link,
  MenuItem,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  TextField,
  Typography,
} from '@mui/material';
import { useState } from 'react';
import { HttpError, Title, useLocaleState, useTranslate } from 'react-admin';
import { Link as RouterLink, useParams } from 'react-router-dom';
import { assignableRoles, searchUsers, type UserFilters } from '../../api/users';
import { AdministratorOnly, LoadMore, RequestError } from '../moderation/shared';
import { UserCardPage } from './UserCardPage';

const accountTypes = ['student', 'employee', 'alumni', 'former_employee'] as const;

function UserSearch({ active }: { active: boolean }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [draft, setDraft] = useState({ q: '', account_type: '', role: '' });
  const [filters, setFilters] = useState<UserFilters>({});
  const query = useInfiniteQuery({
    queryKey: ['admin-users', locale, filters],
    initialPageParam: null as string | null,
    queryFn: ({ pageParam, signal }) => searchUsers(filters, pageParam, signal),
    getNextPageParam: (page) => page.next_page,
    retry: false,
    enabled: active,
  });
  const denied =
    query.error instanceof HttpError && (query.error.status === 401 || query.error.status === 403);
  const results = denied ? undefined : query.data?.pages.flatMap((page) => page.items);
  const users = [...new Map(results?.map((row) => [row.id, row])).values()];

  return (
    <Stack spacing={2}>
      <Typography variant="h5" component="h1">
        {t('app.users.title')}
      </Typography>
      <Stack
        component="form"
        spacing={2}
        direction={{ xs: 'column', md: 'row' }}
        onSubmit={(event) => {
          event.preventDefault();
          const next: UserFilters = {
            q: draft.q.trim() || undefined,
            account_type: (draft.account_type || undefined) as UserFilters['account_type'],
            role: (draft.role || undefined) as UserFilters['role'],
          };
          if (
            next.q === filters.q &&
            next.account_type === filters.account_type &&
            next.role === filters.role
          ) {
            void query.refetch();
          } else {
            setFilters(next);
          }
        }}
      >
        <TextField
          fullWidth
          label={t('app.users.search')}
          value={draft.q}
          onChange={(event) => {
            setDraft({ ...draft, q: event.target.value });
          }}
        />
        <TextField
          select
          fullWidth
          label={t('app.users.accountType')}
          value={draft.account_type}
          onChange={(event) => {
            setDraft({ ...draft, account_type: event.target.value });
          }}
        >
          <MenuItem value="">{t('app.users.all')}</MenuItem>
          {accountTypes.map((type) => (
            <MenuItem key={type} value={type}>
              {t(`app.users.accountTypes.${type}`)}
            </MenuItem>
          ))}
        </TextField>
        <TextField
          select
          fullWidth
          label={t('app.users.role')}
          value={draft.role}
          onChange={(event) => {
            setDraft({ ...draft, role: event.target.value });
          }}
        >
          <MenuItem value="">{t('app.users.all')}</MenuItem>
          {assignableRoles.map((role) => (
            <MenuItem key={role} value={role}>
              {t(`app.users.roles.${role}`)}
            </MenuItem>
          ))}
        </TextField>
        <Button type="submit" variant="contained">
          {t('app.users.find')}
        </Button>
      </Stack>
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      <RequestError error={query.error} />
      {!query.error && results?.length === 0 && <Typography>{t('app.users.noResults')}</Typography>}
      {users.length > 0 && (
        <TableContainer>
          <Table size="small" aria-label={t('app.users.title')}>
            <TableHead>
              <TableRow>
                <TableCell>{t('app.users.name')}</TableCell>
                <TableCell>{t('app.users.email')}</TableCell>
                <TableCell>{t('app.users.accountType')}</TableCell>
              </TableRow>
            </TableHead>
            <TableBody>
              {users.map((row) => (
                <TableRow key={row.id}>
                  <TableCell>
                    <Link component={RouterLink} to={`/users/${encodeURIComponent(row.id)}`}>
                      {[row.first_name, row.last_name].filter(Boolean).join(' ') || row.id}
                    </Link>
                  </TableCell>
                  <TableCell>{row.email ?? t('app.users.unavailable')}</TableCell>
                  <TableCell>{t(`app.users.accountTypes.${row.account_type}`)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </TableContainer>
      )}
      {!denied && query.hasNextPage && (
        <LoadMore load={() => void query.fetchNextPage()} pending={query.isFetching} />
      )}
    </Stack>
  );
}

function UsersContent() {
  const { userId } = useParams();
  return (
    <>
      <Title title="app.users.title" />
      <Stack sx={{ display: userId ? 'none' : undefined }}>
        <UserSearch active={!userId} />
      </Stack>
      {userId && <UserCardPage key={userId} id={userId} />}
    </>
  );
}

export function UsersPage() {
  return (
    <AdministratorOnly>
      <UsersContent />
    </AdministratorOnly>
  );
}

import {
  Alert,
  Button,
  Chip,
  LinearProgress,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  Typography,
} from '@mui/material';
import { useInfiniteQuery } from '@tanstack/react-query';
import { Title, usePermissions, useTranslate } from 'react-admin';
import { Link, useParams } from 'react-router-dom';
import { CaseTime, Value } from './caseFields';
import { caseKinds, firstPosition, loadQueuePage, queueQueryKey } from '../../api/moderationQueue';
import { CaseCard } from './CaseCard';
import { LoadMore, RequestError } from './shared';

export const queueRoute = '/moderation-queue';

export function ModerationQueueRoute() {
  const t = useTranslate();
  const { permissions, isPending, error } = usePermissions<string[]>();
  const { kind, caseId } = useParams();
  const caseKind = caseKinds.find((item) => item === kind);

  if (isPending) return <LinearProgress />;
  if (error) return <RequestError error={error} />;
  if (!permissions?.some((role) => role === 'moderator' || role === 'administrator'))
    return <Alert severity="error">{t('app.moderation.forbidden')}</Alert>;

  return (
    <Stack spacing={2} sx={{ p: 2 }}>
      <Title title={t('app.queue.title')} />
      <Typography component="h1" variant="h5">
        {t('app.queue.title')}
      </Typography>
      {kind ? (
        <>
          <Button component={Link} to={queueRoute} sx={{ alignSelf: 'flex-start' }}>
            {t('app.queue.back')}
          </Button>
          {caseKind && caseId ? (
            <CaseCard key={`${caseKind}:${caseId}`} kind={caseKind} id={caseId} />
          ) : (
            <Alert severity="error">{t('app.queue.missing')}</Alert>
          )}
        </>
      ) : (
        <QueueTable />
      )}
    </Stack>
  );
}

function QueueTable() {
  const t = useTranslate();
  const query = useInfiniteQuery({
    queryKey: queueQueryKey,
    initialPageParam: firstPosition,
    queryFn: ({ pageParam, signal }) => loadQueuePage(pageParam, signal),
    getNextPageParam: (last) => last.next,
    retry: false,
    gcTime: 0,
  });
  if (query.isPending) return <LinearProgress />;

  const rows = [
    ...new Map(
      query.data?.pages.flatMap(({ rows }) =>
        rows.map((row) => [`${row.kind}:${row.id}`, row] as const),
      ),
    ).values(),
  ];
  return (
    <>
      <RequestError error={query.error} />
      {query.isError && (
        <Button onClick={() => void query.refetch()}>{t('app.queue.retry')}</Button>
      )}
      {!query.isError && !rows.length && <Typography>{t('app.queue.empty')}</Typography>}
      {!query.isError && rows.length > 0 && (
        <TableContainer component={Paper}>
          <Table size="small" aria-label={t('app.queue.title')}>
            <TableHead>
              <TableRow>
                {['case', 'subject', 'opened', 'deadline', 'priority'].map((name) => (
                  <TableCell key={name}>{t(`app.queue.${name}`)}</TableCell>
                ))}
              </TableRow>
            </TableHead>
            <TableBody>
              {rows.map((row) => (
                <TableRow key={`${row.kind}:${row.id}`}>
                  <TableCell>
                    <Link to={`${queueRoute}/${row.kind}/${row.id}`}>
                      {t(`app.queue.values.${row.kind}`)} · {row.id.slice(0, 8)}
                    </Link>
                  </TableCell>
                  <TableCell>
                    <Value value={row.subject} />
                  </TableCell>
                  <TableCell>
                    <CaseTime iso={row.openedAt} />
                  </TableCell>
                  <TableCell>
                    <CaseTime iso={row.deadline} />
                    {row.deadline && (
                      <Stack direction="row" spacing={1} sx={{ mt: 0.5 }}>
                        <Chip
                          size="small"
                          label={t('app.queue.targetHours', { hours: row.targetHours })}
                        />
                        {row.overdue && (
                          <Chip size="small" color="error" label={t('app.queue.overdue')} />
                        )}
                      </Stack>
                    )}
                  </TableCell>
                  <TableCell>
                    <Value value={['normal', 'priority', 'autoHidden'][row.priority]} />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </TableContainer>
      )}
      {!query.isError && query.hasNextPage && (
        <LoadMore load={() => void query.fetchNextPage()} pending={query.isFetching} />
      )}
    </>
  );
}

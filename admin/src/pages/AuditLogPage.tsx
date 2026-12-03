import {
  Alert,
  Button,
  Checkbox,
  FormControlLabel,
  Paper,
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
import { useQuery } from '@tanstack/react-query';
import { useState, type SubmitEvent } from 'react';
import { HttpError, Title, useLocaleState, usePermissions, useTranslate } from 'react-admin';
import { auditDateFormat, auditUuid, listAuditRecords, type AuditFilters } from '../api/audit';
import { isProblemDetails } from '../providers/problemDetails';
import { AuditRecordDialog } from './AuditRecordDialog';

const filterFields = ['actor_id', 'object_type', 'object_id', 'action'] as const;
const fromField = 'occurred_from';
const toField = 'occurred_to';

function utcInstant(value: string) {
  if (!value) return undefined;
  const date = new Date(`${value}Z`);
  return Number.isFinite(date.getTime()) ? date.toISOString() : undefined;
}

export function AuditLogPage() {
  const t = useTranslate();
  const { permissions, isPending, error } = usePermissions<string[]>();
  return (
    <Stack spacing={2} sx={{ py: 2 }}>
      <Title title="app.audit.title" />
      <Typography variant="h5" component="h1">
        {t('app.audit.title')}
      </Typography>
      {isPending ? (
        <Typography role="status">{t('ra.message.loading')}</Typography>
      ) : error ? (
        <Alert severity="error">{t('app.audit.loadError')}</Alert>
      ) : permissions?.includes('administrator') ? (
        <AuditLog />
      ) : (
        <Alert severity="error">{t('app.audit.forbidden')}</Alert>
      )}
    </Stack>
  );
}

function AuditLog() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [filters, setFilters] = useState<AuditFilters>({});
  const [filterError, setFilterError] = useState<string>();
  const [ownCase, setOwnCase] = useState(false);
  const [cursors, setCursors] = useState<string[]>([]);
  const [selectedId, setSelectedId] = useState<string>();
  const page = useQuery({
    queryKey: ['audit-log', filters, cursors.at(-1)],
    queryFn: ({ signal }) => listAuditRecords(filters, cursors.at(-1), signal),
    retry: false,
    gcTime: 0,
  });
  const dateFormat = auditDateFormat(locale);
  const selected = page.data?.items.find((row) => row.id === selectedId);

  const firstPage = () => {
    setSelectedId(undefined);
    setCursors([]);
  };

  const applyFilters = (event: SubmitEvent<HTMLFormElement>) => {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const value = (field: string) => {
      const entry = data.get(field);
      return typeof entry === 'string' ? entry.trim() : '';
    };
    const actorId = value('actor_id');
    const objectId = value('object_id');
    if ([actorId, objectId].some((id) => id && !auditUuid.test(id))) {
      setFilterError('app.audit.invalidId');
      return;
    }
    const from = utcInstant(value(fromField));
    const to = utcInstant(value(toField));
    if ((from && to && from >= to) || (value(fromField) && !from) || (value(toField) && !to)) {
      setFilterError('app.audit.invalidRange');
      return;
    }
    setFilterError(undefined);
    firstPage();
    setFilters({
      actor_id: actorId || undefined,
      object_id: objectId || undefined,
      action: value('action') || undefined,
      object_type: value('object_type') || undefined,
      own_case: data.has('own_case') || undefined,
      occurred_from: from,
      occurred_to: to,
    });
  };

  const problem = page.error instanceof HttpError ? page.error : undefined;
  const invalidCursor = isProblemDetails(problem?.body) && problem.body.code === 'invalid_cursor';
  const errorKey =
    problem?.status === 403
      ? 'forbidden'
      : problem?.status === 409
        ? 'conflict'
        : invalidCursor
          ? 'invalidCursor'
          : 'loadError';
  const nextCursor = page.data?.next_page;
  const pageUnavailable = page.isPending || page.isError;

  return (
    <>
      <Stack component={Paper} variant="outlined" sx={{ p: 2 }}>
        <Stack
          component="form"
          aria-label={t('app.audit.filters')}
          spacing={2}
          onSubmit={applyFilters}
          onReset={() => {
            setFilters({});
            setFilterError(undefined);
            setOwnCase(false);
            firstPage();
          }}
        >
          <Stack direction={{ xs: 'column', lg: 'row' }} spacing={2} useFlexGap>
            {filterFields.map((field) => (
              <TextField key={field} name={field} label={t(`app.audit.field.${field}`)} fullWidth />
            ))}
          </Stack>
          <Stack direction={{ xs: 'column', lg: 'row' }} spacing={2} useFlexGap>
            {[fromField, toField].map((field) => (
              <TextField
                key={field}
                name={field}
                type="datetime-local"
                label={t(`app.audit.${field}`)}
                slotProps={{ inputLabel: { shrink: true }, htmlInput: { step: 1 } }}
              />
            ))}
            <FormControlLabel
              control={
                <Checkbox
                  name="own_case"
                  checked={ownCase}
                  onChange={(event) => {
                    setOwnCase(event.target.checked);
                  }}
                />
              }
              label={t('app.audit.ownOnly')}
            />
          </Stack>
          {filterError && <Alert severity="error">{t(filterError)}</Alert>}
          <Stack direction="row" spacing={1}>
            <Button type="submit" variant="contained">
              {t('app.audit.apply')}
            </Button>
            <Button type="reset">{t('app.audit.clear')}</Button>
          </Stack>
        </Stack>
      </Stack>
      {page.isError ? (
        <Alert
          severity="error"
          action={
            <Button
              color="inherit"
              onClick={() => {
                if (invalidCursor && cursors.length) firstPage();
                else void page.refetch();
              }}
            >
              {t(invalidCursor && cursors.length ? 'app.audit.first' : 'app.audit.retry')}
            </Button>
          }
        >
          {t(`app.audit.${errorKey}`)}
        </Alert>
      ) : page.isPending ? (
        <Typography role="status">{t('ra.message.loading')}</Typography>
      ) : page.data.items.length === 0 ? (
        <Typography role="status">{t('app.audit.empty')}</Typography>
      ) : (
        <TableContainer component={Paper} variant="outlined">
          <Table size="small" aria-label={t('app.audit.title')}>
            <TableHead>
              <TableRow>
                {['occurred_at', 'actor_id', 'action', 'object_type', 'own_case', 'details'].map(
                  (field) => (
                    <TableCell key={field}>{t(`app.audit.field.${field}`)}</TableCell>
                  ),
                )}
              </TableRow>
            </TableHead>
            <TableBody>
              {page.data.items.map((record) => (
                <TableRow key={record.id}>
                  <TableCell>
                    <time dateTime={record.occurred_at}>
                      {dateFormat.format(new Date(record.occurred_at))}
                    </time>
                  </TableCell>
                  <TableCell>{record.actor_id ?? t('app.audit.system')}</TableCell>
                  <TableCell>{record.action}</TableCell>
                  <TableCell>
                    {record.object_type}
                    {record.object_id && (
                      <Typography variant="body2">{record.object_id}</Typography>
                    )}
                  </TableCell>
                  <TableCell>{t(record.own_case ? 'app.audit.yes' : 'app.audit.no')}</TableCell>
                  <TableCell>
                    <Button
                      onClick={() => {
                        setSelectedId(record.id);
                      }}
                    >
                      {t('app.audit.open')}
                    </Button>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </TableContainer>
      )}
      <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
        <Button
          disabled={!cursors.length}
          onClick={() => {
            setSelectedId(undefined);
            setCursors((current) => current.slice(0, -1));
          }}
        >
          {t('app.audit.previous')}
        </Button>
        <Typography role="status">{t('app.audit.page', { number: cursors.length + 1 })}</Typography>
        <Button
          disabled={pageUnavailable || !nextCursor}
          onClick={() => {
            if (nextCursor) {
              setSelectedId(undefined);
              setCursors((current) => [...current, nextCursor]);
            }
          }}
        >
          {t('app.audit.next')}
        </Button>
      </Stack>
      {!pageUnavailable && selected && (
        <AuditRecordDialog
          record={selected}
          locale={locale}
          onClose={() => {
            setSelectedId(undefined);
          }}
        />
      )}
    </>
  );
}

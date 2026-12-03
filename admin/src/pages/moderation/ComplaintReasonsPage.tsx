import {
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  List,
  ListItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { HttpError, Title, useLocaleState, useNotify, useTranslate } from 'react-admin';
import { Link, useNavigate, useParams } from 'react-router-dom';
import {
  createComplaintReason,
  getComplaintReason,
  updateComplaintReason,
  useComplaintReasons,
  useDocumentHistory,
  type ComplaintReason,
  type NewReason,
  type ReasonEdit,
} from '../../api/moderation';
import { isProblemDetails } from '../../providers/problemDetails';
import { LoadMore, RequestError } from './shared';
import { useIdempotentMutation } from './useIdempotentMutation';

const path = '/complaint-reasons';

export function ComplaintReasonsPage() {
  const t = useTranslate();
  const { reasonId } = useParams();
  const [locale] = useLocaleState();
  return (
    <Stack spacing={3} sx={{ maxWidth: 840, py: 2 }}>
      <Title title="app.reasons.title" />
      <Typography variant="h5" component="h1">
        {t('app.reasons.title')}
      </Typography>
      {reasonId ? (
        <>
          <Button component={Link} to={path} sx={{ alignSelf: 'start' }}>
            {t('app.reasons.back')}
          </Button>
          {reasonId === 'new' ? (
            <ReasonForm key="new" />
          ) : (
            <ExistingReason key={reasonId} id={reasonId} />
          )}
        </>
      ) : (
        <ReasonsList locale={locale} />
      )}
    </Stack>
  );
}

function ReasonsList({ locale }: { locale: string }) {
  const t = useTranslate();
  const reasons = useComplaintReasons();
  const items = reasons.data?.pages.flatMap((page) => page.items);
  return (
    <>
      <Button component={Link} to={`${path}/new`} variant="contained" sx={{ alignSelf: 'start' }}>
        {t('app.reasons.new')}
      </Button>
      <RequestError error={reasons.error} />
      {reasons.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {items?.length === 0 && <Typography>{t('app.reasons.empty')}</Typography>}
      {items && (
        <List disablePadding>
          {items.map((reason) => (
            <ListItem divider key={reason.id} disableGutters>
              <Stack
                direction={{ xs: 'column', sm: 'row' }}
                sx={{ justifyContent: 'space-between', width: '100%' }}
                spacing={1}
              >
                <Stack sx={{ minWidth: 0 }}>
                  <Typography variant="subtitle1">
                    {locale === 'ru' ? reason.name_ru : reason.name_en}
                  </Typography>
                  <Typography variant="body2" color="text.secondary">
                    {reason.code} ·{' '}
                    {t(reason.active ? 'app.reasons.active' : 'app.reasons.inactive')}
                  </Typography>
                  <Button
                    component={Link}
                    to={`/documents/${reason.rules_document_id}`}
                    sx={{
                      alignSelf: 'start',
                      textAlign: 'left',
                      overflowWrap: 'anywhere',
                    }}
                  >
                    {t('app.reasons.basis', {
                      version: reason.rules_version,
                      clause: reason.rules_clause,
                    })}
                  </Button>
                </Stack>
                <Button component={Link} to={`${path}/${reason.id}`} sx={{ alignSelf: 'start' }}>
                  {t('ra.action.edit')}
                </Button>
              </Stack>
            </ListItem>
          ))}
        </List>
      )}
      {reasons.hasNextPage && (
        <LoadMore pending={reasons.isFetching} load={() => void reasons.fetchNextPage()} />
      )}
    </>
  );
}

function ExistingReason({ id }: { id: string }) {
  const t = useTranslate();
  const detail = useQuery({
    queryKey: ['admin-complaint-reason', id],
    queryFn: ({ signal }) => getComplaintReason(id, signal),
    staleTime: Infinity,
  });
  return (
    <>
      <RequestError error={detail.error} />
      {detail.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {detail.data && (
        <ReasonForm
          key={detail.data.version}
          reason={detail.data}
          reloading={detail.isFetching}
          reload={() => void detail.refetch()}
        />
      )}
    </>
  );
}

function ReasonForm({
  reason,
  reload,
  reloading,
}: {
  reason?: ComplaintReason;
  reload?: () => void;
  reloading?: boolean;
}) {
  const t = useTranslate();
  const notify = useNotify();
  const navigate = useNavigate();
  const queries = useQueryClient();
  const rules = useDocumentHistory('community_rules');
  const versions = rules.data?.pages.flatMap((page) => page.items) ?? [];
  const [code, setCode] = useState(reason?.code ?? '');
  const [ru, setRu] = useState(reason?.name_ru ?? '');
  const [en, setEn] = useState(reason?.name_en ?? '');
  const [rulesId, setRulesId] = useState(reason?.rules_document_id ?? '');
  const [clause, setClause] = useState(reason?.rules_clause ?? '');
  const [deactivating, setDeactivating] = useState(false);
  const mutation = useIdempotentMutation(
    (action: { create: NewReason } | { update: ReasonEdit }, key) => {
      if ('create' in action) return createComplaintReason(action.create, key);
      if (!reason) throw new Error('An update requires a complaint reason');
      return updateComplaintReason(reason.id, action.update, key);
    },
    (result) => {
      queries.setQueryData(['admin-complaint-reason', result.id], result);
      void queries.invalidateQueries({ queryKey: ['admin-complaint-reasons'] });
      notify('app.reasons.saved', { type: 'success' });
      void navigate(path);
    },
  );
  const disabled = mutation.isPending || Boolean(reloading);
  const valid = Boolean(code.trim() && ru.trim() && en.trim() && rulesId && clause.trim());
  const problem =
    mutation.error instanceof HttpError && isProblemDetails(mutation.error.body)
      ? mutation.error.body
      : null;
  const stale = problem?.code === 'complaint_reason_version_conflict';
  const error = (
    <>
      <RequestError error={mutation.error} />
      {stale && reload && (
        <Button
          disabled={disabled}
          onClick={() => {
            setDeactivating(false);
            reload();
          }}
        >
          {t('app.reasons.reload')}
        </Button>
      )}
    </>
  );
  const changeStatus = (active: boolean) => {
    if (reason) mutation.submit({ update: { version: reason.version, active } });
  };

  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        if (!valid || stale || disabled || deactivating) return;
        const fields = {
          name_ru: ru.trim(),
          name_en: en.trim(),
          rules_document_id: rulesId,
          rules_clause: clause.trim(),
        };
        mutation.submit(
          reason
            ? { update: { version: reason.version, ...fields } }
            : { create: { code: code.trim(), ...fields } },
        );
      }}
    >
      <Typography variant="h6" component="h2">
        {t(reason ? 'app.reasons.edit' : 'app.reasons.new')}
      </Typography>
      <TextField
        id="reason-code"
        label={t('app.reasons.code')}
        required
        disabled={disabled || Boolean(reason)}
        helperText={reason ? undefined : t('app.reasons.codeHint')}
        value={code}
        onChange={(event) => {
          setCode(event.target.value);
        }}
      />
      <TextField
        id="reason-ru"
        label={t('app.moderation.ru')}
        required
        disabled={disabled}
        value={ru}
        onChange={(event) => {
          setRu(event.target.value);
        }}
      />
      <TextField
        id="reason-en"
        label={t('app.moderation.en')}
        required
        disabled={disabled}
        value={en}
        onChange={(event) => {
          setEn(event.target.value);
        }}
      />
      <TextField
        id="reason-rules"
        label={t('app.reasons.rules')}
        required
        disabled={disabled}
        select
        slotProps={{ select: { native: true }, inputLabel: { shrink: true } }}
        value={rulesId}
        onChange={(event) => {
          setRulesId(event.target.value);
        }}
      >
        <option value="">{t('app.reasons.chooseRules')}</option>
        {reason && !versions.some((version) => version.id === reason.rules_document_id) && (
          <option value={reason.rules_document_id}>
            {t('app.moderation.version', { version: reason.rules_version })}
          </option>
        )}
        {versions.map((version) => (
          <option key={version.id} value={version.id}>
            {t('app.moderation.version', { version: version.version })}
          </option>
        ))}
      </TextField>
      <RequestError error={rules.error} />
      {rules.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {rules.hasNextPage && (
        <LoadMore pending={rules.isFetching} load={() => void rules.fetchNextPage()} />
      )}
      <TextField
        id="reason-clause"
        label={t('app.reasons.clause')}
        required
        disabled={disabled}
        value={clause}
        onChange={(event) => {
          setClause(event.target.value);
        }}
      />
      {!deactivating && error}
      <Stack direction="row" spacing={1}>
        <Button type="submit" variant="contained" disabled={!valid || disabled || stale}>
          {t('ra.action.save')}
        </Button>
        {reason && (
          <Button
            disabled={disabled || stale}
            color={reason.active ? 'error' : 'primary'}
            onClick={() => {
              mutation.reset();
              if (reason.active) setDeactivating(true);
              else changeStatus(true);
            }}
          >
            {t(reason.active ? 'app.reasons.deactivate' : 'app.reasons.reactivate')}
          </Button>
        )}
      </Stack>
      {deactivating && (
        <Dialog
          open
          aria-labelledby="reason-deactivate-title"
          onClose={
            disabled
              ? undefined
              : () => {
                  setDeactivating(false);
                }
          }
        >
          <DialogTitle id="reason-deactivate-title">{t('app.reasons.deactivateTitle')}</DialogTitle>
          <DialogContent>
            <Stack spacing={2}>
              <Typography>{t('app.reasons.deactivateImpact')}</Typography>
              {error}
            </Stack>
          </DialogContent>
          <DialogActions>
            <Button
              disabled={disabled}
              onClick={() => {
                mutation.reset();
                setDeactivating(false);
              }}
            >
              {t('ra.action.cancel')}
            </Button>
            <Button
              disabled={disabled || stale}
              color="error"
              onClick={() => {
                changeStatus(false);
              }}
            >
              {t('app.reasons.deactivate')}
            </Button>
          </DialogActions>
        </Dialog>
      )}
    </Stack>
  );
}

import { useState } from 'react';
import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  MenuItem,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useQueryClient } from '@tanstack/react-query';
import { HttpError, useLocaleState, useNotify, useTranslate } from 'react-admin';
import { Link, Navigate } from 'react-router-dom';
import {
  referenceKey,
  useReferenceEntry,
  useReferenceList,
  writeReference,
  type ReferenceEntry,
  type ReferenceInput,
  type ReferenceKind,
  type ReferenceWrite,
} from '../../api/referenceData';
import { isProblemDetails } from '../../providers/problemDetails';
import { RequestError } from '../moderation/shared';
import { useIdempotentMutation } from '../moderation/useIdempotentMutation';
import { cityName, hasCampus, problemCode, referencePath } from './shared';

const localizedFields = ['code', 'name_ru', 'name_en'] as const;
const domainFields = ['domain', 'account_type'] as const;
type Field =
  (typeof localizedFields)[number] | (typeof domainFields)[number] | 'city_id' | 'timezone';
type Draft = Partial<Record<Field, string>>;
type ConflictChoices = Partial<Record<Field, 'draft' | 'server'>>;

function editorFields(kind: ReferenceKind): readonly Field[] {
  if (kind === 'email-domains') return domainFields;
  if (kind === 'cities') return [...localizedFields, 'timezone'];
  return hasCampus(kind) ? [...localizedFields, 'city_id'] : localizedFields;
}

function fieldErrors(error: unknown): Record<string, string> {
  if (!(error instanceof HttpError) || !isProblemDetails(error.body)) return {};
  // Discriminated unions prefix field paths with the reference kind.
  return Object.fromEntries(
    Object.entries(error.body.errors ?? {}).flatMap(([path, message]): [string, string][] =>
      typeof message === 'string' ? [[path.split('.').at(-1) ?? path, message]] : [],
    ),
  );
}

function WriteError({ error }: { error: unknown }) {
  const t = useTranslate();
  switch (problemCode(error)) {
    case 'reference_duplicate':
      return <Alert severity="error">{t('app.referenceData.duplicate')}</Alert>;
    case 'reference_in_use':
      return <Alert severity="error">{t('app.referenceData.inUse')}</Alert>;
    case 'reference_city_unknown':
      return <Alert severity="error">{t('app.referenceData.unknownCity')}</Alert>;
    default:
      if (error instanceof HttpError && error.status === 403)
        return <Alert severity="error">{t('app.moderation.forbidden')}</Alert>;
      return <RequestError error={error} />;
  }
}

function EditorForm({ kind, initial }: { kind: ReferenceKind; initial?: ReferenceEntry }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const notify = useNotify();
  const queries = useQueryClient();
  const [entry, setEntry] = useState(initial);
  const [draft, setDraft] = useState<Draft>({});
  const [confirming, setConfirming] = useState(false);
  const [choices, setChoices] = useState<ConflictChoices>({});
  const cities = useReferenceList('cities', hasCampus(kind));
  const options = cities.data ?? [];
  const mutation = useIdempotentMutation(
    async (input: ReferenceWrite, key) => {
      try {
        await writeReference(input, key);
      } catch (error) {
        if (problemCode(error) === 'reference_city_unknown') void cities.refetch();
        throw error;
      }
    },
    () => {
      void queries.invalidateQueries({ queryKey: referenceKey });
      notify('app.referenceData.saved', { type: 'success' });
    },
  );
  const code = problemCode(mutation.error);
  const stale = code === 'reference_stale';
  const latest = useReferenceEntry(kind, stale ? (entry?.id ?? '') : '', entry?.version);
  const latestEntry = latest.isSuccess && !latest.isFetching ? latest.data : undefined;
  const errors = fieldErrors(mutation.error);
  const fields = editorFields(kind);
  const previous: Draft = entry ?? {};
  const current: Draft = latestEntry ?? {};
  const serverChanges = fields.filter((field) => current[field] !== previous[field]);
  const overlaps = serverChanges.filter(
    (field) => draft[field] !== undefined && draft[field] !== current[field],
  );
  const value = (field: Field) => draft[field] ?? previous[field] ?? '';
  const blocked = mutation.isPending || stale;
  const cityRequired = hasCampus(kind) && !entry;
  const hasSelectedCity = options.some(({ id }) => id === value('city_id'));
  const cityUnavailable =
    cityRequired && (cities.isFetching || !cities.isSuccess || !hasSelectedCity);
  const domain = entry?.kind === 'email-domains' ? entry : undefined;
  const action = domain ? (domain.active ? 'retire' : 'reactivate') : 'delete';

  function submit() {
    const localized = { code: value('code'), name_ru: value('name_ru'), name_en: value('name_en') };
    let body: ReferenceInput;
    switch (kind) {
      case 'email-domains': {
        const account_type = value('account_type');
        if (account_type !== 'student' && account_type !== 'employee') return;
        body = { kind, domain: value('domain'), account_type, active: true };
        break;
      }
      case 'cities':
        body = { kind, ...localized, timezone: value('timezone') };
        break;
      case 'dormitories':
      case 'faculties':
        body = { kind, ...localized, city_id: value('city_id') };
        break;
      default:
        body = { kind, ...localized };
    }
    mutation.submit(
      entry
        ? { method: 'PUT', id: entry.id, version: entry.version, body }
        : { method: 'POST', body },
    );
  }

  function confirmAction() {
    if (!entry || blocked) return;
    setConfirming(false);
    const { id, version } = entry;
    if (domain && !domain.active) {
      const { kind, domain: host, account_type } = domain;
      mutation.submit({
        method: 'PUT',
        id,
        version,
        body: { kind, domain: host, account_type, active: true },
      });
    } else {
      mutation.submit({ method: 'DELETE', id, version, kind });
    }
  }

  if (mutation.isSuccess) return <Navigate to={referencePath(kind)} replace />;

  return (
    <Stack component={Paper} variant="outlined" spacing={2} sx={{ p: 2, maxWidth: 640 }}>
      <Typography variant="h6" component="h2">
        {t(`app.referenceData.kinds.${kind}`)} · {t(entry ? 'ra.action.edit' : 'ra.action.create')}
      </Typography>
      {hasCampus(kind) && <RequestError error={cities.error} />}
      {stale ? (
        <Alert severity="warning">
          <Stack spacing={1}>
            <Typography>{t('app.referenceData.stale')}</Typography>
            {latest.isFetching && <Typography>{t('ra.message.loading')}</Typography>}
            <RequestError error={latest.error} />
            {latest.isError && (
              <Button onClick={() => void latest.refetch()}>{t('app.referenceData.retry')}</Button>
            )}
            {latestEntry && (
              <>
                <Typography>
                  {t('app.referenceData.latest', { version: latestEntry.version })}
                </Typography>
                {serverChanges.map((field) => {
                  const label = t(`app.referenceData.fields.${field}`);
                  return overlaps.includes(field) ? (
                    <TextField
                      key={field}
                      select
                      fullWidth
                      label={t('app.referenceData.resolveField', { field: label })}
                      value={choices[field] ?? ''}
                      helperText={t('app.referenceData.serverValue', { value: current[field] })}
                      onChange={(event) => {
                        const choice = event.target.value;
                        if (choice === 'draft' || choice === 'server') {
                          setChoices((values) => ({ ...values, [field]: choice }));
                        }
                      }}
                    >
                      <MenuItem value="draft">
                        {t('app.referenceData.draftValue', { value: draft[field] })}
                      </MenuItem>
                      <MenuItem value="server">
                        {t('app.referenceData.serverValue', { value: current[field] })}
                      </MenuItem>
                    </TextField>
                  ) : (
                    <Typography key={field} variant="body2">
                      {label} · {current[field]}
                    </Typography>
                  );
                })}
                {latestEntry.kind === 'email-domains' && (
                  <Typography variant="body2">
                    {t(`app.referenceData.${latestEntry.active ? 'active' : 'retired'}`)}
                  </Typography>
                )}
                <Button
                  disabled={overlaps.some((field) => !choices[field])}
                  onClick={() => {
                    setDraft(
                      Object.fromEntries(
                        fields
                          .filter(
                            (field) =>
                              choices[field] !== 'server' &&
                              draft[field] !== undefined &&
                              draft[field] !== current[field],
                          )
                          .map((field) => [field, draft[field]]),
                      ),
                    );
                    setEntry(latestEntry);
                    setChoices({});
                    mutation.reset();
                  }}
                >
                  {t('app.referenceData.useLatest')}
                </Button>
              </>
            )}
          </Stack>
        </Alert>
      ) : code === 'validation_failed' &&
        Object.keys(errors).length > 0 &&
        Object.keys(errors).every((field) => fields.some((input) => input === field)) ? (
        <Alert severity="error">{t('app.referenceData.invalid')}</Alert>
      ) : (
        <WriteError error={mutation.error} />
      )}
      <Stack
        component="form"
        spacing={2}
        onSubmit={(event) => {
          event.preventDefault();
          if (!blocked && !domain && !cityUnavailable) submit();
        }}
      >
        {fields.map((field) => {
          const immutable = Boolean(entry) && (Boolean(domain) || field === 'city_id');
          const citySelect = field === 'city_id' && !immutable;
          const accountSelect = field === 'account_type' && !immutable;
          const storedValue = value(field);
          const displayValue =
            immutable && field === 'city_id'
              ? cityName(options, storedValue, locale)
              : immutable && field === 'account_type'
                ? t(`app.referenceData.accountTypes.${storedValue}`)
                : citySelect && !hasSelectedCity
                  ? ''
                  : storedValue;
          return (
            <TextField
              key={field}
              name={field}
              label={t(`app.referenceData.fields.${field}`)}
              select={citySelect || accountSelect}
              value={displayValue}
              disabled={blocked || (citySelect && (cities.isFetching || !cities.isSuccess))}
              required={!immutable}
              slotProps={{ input: { readOnly: immutable } }}
              error={Boolean(errors[field])}
              helperText={
                errors[field] ??
                (field === 'timezone' ? t('app.referenceData.timezoneHelp') : undefined)
              }
              onChange={(event) => {
                const next = event.target.value;
                setDraft((values) => ({
                  ...values,
                  [field]: next === previous[field] ? undefined : next,
                }));
              }}
            >
              {citySelect &&
                options.map(({ id }) => (
                  <MenuItem key={id} value={id}>
                    {cityName(options, id, locale)}
                  </MenuItem>
                ))}
              {accountSelect &&
                (['student', 'employee'] as const).map((type) => (
                  <MenuItem key={type} value={type}>
                    {t(`app.referenceData.accountTypes.${type}`)}
                  </MenuItem>
                ))}
            </TextField>
          );
        })}
        {domain && (
          <Typography>{t(`app.referenceData.${domain.active ? 'active' : 'retired'}`)}</Typography>
        )}
        <Stack direction="row" spacing={1}>
          {!domain && (
            <Button type="submit" variant="contained" disabled={blocked || cityUnavailable}>
              {t('ra.action.save')}
            </Button>
          )}
          {entry && (
            <Button
              color={action === 'reactivate' ? 'primary' : 'error'}
              disabled={blocked}
              onClick={() => {
                setConfirming(true);
              }}
            >
              {t(`app.referenceData.${action}`)}
            </Button>
          )}
          <Button component={Link} to={referencePath(kind)}>
            {t('ra.action.cancel')}
          </Button>
        </Stack>
      </Stack>
      <Dialog
        open={confirming}
        onClose={() => {
          setConfirming(false);
        }}
        aria-labelledby="reference-action-title"
      >
        <DialogTitle id="reference-action-title">{t(`app.referenceData.${action}`)}</DialogTitle>
        <DialogContent>
          {t(`app.referenceData.${action}Confirm`, {
            name: domain?.domain ?? (locale === 'ru' ? previous.name_ru : previous.name_en),
          })}
        </DialogContent>
        <DialogActions>
          <Button
            onClick={() => {
              setConfirming(false);
            }}
            autoFocus
          >
            {t('ra.action.cancel')}
          </Button>
          <Button color={action === 'reactivate' ? 'primary' : 'error'} onClick={confirmAction}>
            {t(`app.referenceData.${action}`)}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}

export function ReferenceEditor({ kind, entryId }: { kind: ReferenceKind; entryId: string }) {
  const t = useTranslate();
  const isNew = entryId === 'new';
  const query = useReferenceEntry(kind, isNew ? '' : entryId);
  if (isNew) return <EditorForm kind={kind} />;
  if (query.data) return <EditorForm kind={kind} initial={query.data} />;
  if (query.isPending) return <Typography>{t('ra.message.loading')}</Typography>;
  return <RequestError error={query.error} />;
}

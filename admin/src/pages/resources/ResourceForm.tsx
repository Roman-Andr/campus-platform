import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  IconButton,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import CloseIcon from '@mui/icons-material/Close';
import { useState } from 'react';
import { HttpError, useLocaleState, useTranslate } from 'react-admin';
import {
  saveResource,
  type ManagedResource,
  type ResourceInput,
  type ResourcePlaces,
} from '../../api/resources';
import { isProblemDetails } from '../../providers/problemDetails';
import { useIdempotentMutation } from '../moderation/useIdempotentMutation';

const numberFields = ['slot_minutes', 'consecutive_limit', 'daily_limit'] as const;
const fields = ['name_ru', 'name_en', 'description', ...numberFields] as const;
type Field = (typeof fields)[number];
interface HoursRow {
  key: string;
  weekday: number;
  opens: string;
  closes: string;
}

const timeLabel = (minutes: number) =>
  [Math.floor(minutes / 60), minutes % 60].map((part) => String(part).padStart(2, '0')).join(':');

function parseTime(text: string) {
  const match = /^(\d{1,2}):(\d{2})$/.exec(text.trim());
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  return minute < 60 && (hour < 24 || (hour === 24 && minute === 0)) ? hour * 60 + minute : null;
}

export function ResourceForm({
  resource,
  places,
  onClose,
}: {
  resource?: ManagedResource;
  places: ResourcePlaces;
  onClose: () => void;
}) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const settings = resource?.pending_change?.settings ?? resource;
  const [city, setCity] = useState(settings?.city_id ?? '');
  const [area, setArea] = useState(
    settings?.dormitory_id
      ? 'dormitory:' + settings.dormitory_id
      : settings?.faculty_id
        ? 'faculty:' + settings.faculty_id
        : 'university',
  );
  const [draft, setDraft] = useState<Record<Field, string>>({
    name_ru: resource?.name_ru ?? '',
    name_en: resource?.name_en ?? '',
    description: resource?.description ?? '',
    slot_minutes: String(settings?.slot_minutes ?? ''),
    consecutive_limit: String(settings?.consecutive_limit ?? ''),
    daily_limit: String(settings?.daily_limit ?? ''),
  });
  const [hours, setHours] = useState<HoursRow[]>(() =>
    (settings?.hours ?? []).map(({ weekday, opens, closes }, index) => ({
      key: String(index),
      weekday,
      opens: timeLabel(opens),
      closes: timeLabel(closes),
    })),
  );
  const [localErrors, setLocalErrors] = useState<Record<string, string>>({});
  const [confirming, setConfirming] = useState(false);
  const mutation = useIdempotentMutation(
    ({ body, defer }: { body: ResourceInput; defer: boolean }, key) =>
      saveResource(body, key, resource, defer),
    onClose,
  );
  const label = (name: string) => t('app.resources.' + name);
  const problem =
    mutation.error instanceof HttpError && isProblemDetails(mutation.error.body)
      ? mutation.error.body
      : null;
  // The HTTP client maps Problem Details pointers to dotted field paths.
  const serverErrors = problem?.errors as unknown as Record<string, string> | undefined;
  const errorAt = (field: string) => localErrors[field] ?? serverErrors?.[field];
  const blocked = mutation.isPending || problem?.code === 'booking_resource_stale';
  const zone = places.cities.find((option) => option.id === city)?.timezone;
  const date = problem?.available_at;
  const weekdays = new Intl.DateTimeFormat(locale, { weekday: 'long', timeZone: 'UTC' });

  function change(field: string, update: () => void) {
    mutation.reset();
    setLocalErrors((previous) => {
      return Object.fromEntries(Object.entries(previous).filter(([key]) => key !== field));
    });
    update();
  }

  function updateHours(row: HoursRow, changes: Partial<HoursRow>) {
    setHours((rows) => rows.map((item) => (item.key === row.key ? { ...item, ...changes } : item)));
  }

  function submit() {
    const errors: Record<string, string> = {};
    if (!city) errors.city_id = label('required');
    for (const field of ['name_ru', 'name_en'] as const) {
      if (!draft[field].trim()) errors[field] = label('required');
    }
    for (const field of numberFields) {
      if (!/^-?\d+$/.test(draft[field].trim()) || !Number.isSafeInteger(Number(draft[field]))) {
        errors[field] = label('integer');
      }
    }
    const windows = hours.map(({ opens, closes, weekday }, index) => {
      const start = parseTime(opens);
      const end = parseTime(closes);
      if (start === null) errors[`hours.${String(index)}.opens`] = label('time');
      if (end === null) errors[`hours.${String(index)}.closes`] = label('time');
      return { weekday, opens: start ?? 0, closes: end ?? 0 };
    });
    setLocalErrors(errors);
    if (Object.keys(errors).length) return;
    const [kind, id] = area.split(':');
    mutation.submit({
      defer: true,
      body: {
        city_id: city,
        dormitory_id: kind === 'dormitory' ? id : null,
        faculty_id: kind === 'faculty' ? id : null,
        name_ru: draft.name_ru.trim(),
        name_en: draft.name_en.trim(),
        description: draft.description.trim(),
        slot_minutes: Number(draft.slot_minutes),
        consecutive_limit: Number(draft.consecutive_limit),
        daily_limit: Number(draft.daily_limit),
        hours: windows,
        active: resource?.active ?? true,
      },
    });
  }

  function archive() {
    if (!resource) return;
    setConfirming(false);
    mutation.submit({
      defer: false,
      body: {
        city_id: resource.city_id,
        dormitory_id: resource.dormitory_id,
        faculty_id: resource.faculty_id,
        name_ru: resource.name_ru,
        name_en: resource.name_en,
        description: resource.description,
        hours: resource.hours,
        slot_minutes: resource.slot_minutes,
        consecutive_limit: resource.consecutive_limit,
        daily_limit: resource.daily_limit,
        active: false,
      },
    });
  }

  return (
    <Dialog open onClose={mutation.isPending ? undefined : onClose} maxWidth="sm" fullWidth>
      <DialogTitle>{label(resource ? 'edit' : 'create')}</DialogTitle>
      {confirming ? (
        <>
          <DialogContent>{label('archiveHint')}</DialogContent>
          <DialogActions>
            <Button
              onClick={() => {
                setConfirming(false);
              }}
            >
              {t('ra.action.cancel')}
            </Button>
            <Button color="warning" onClick={archive}>
              {label('archive')}
            </Button>
          </DialogActions>
        </>
      ) : (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            submit();
          }}
          noValidate
        >
          <DialogContent>
            <Stack spacing={2}>
              {mutation.error && (
                <Alert severity="error">
                  {date && zone
                    ? t('app.resources.retryAfter', {
                        date: new Intl.DateTimeFormat(locale, {
                          dateStyle: 'medium',
                          timeStyle: 'short',
                          timeZone: zone,
                        }).format(new Date(date)),
                        zone,
                      })
                    : (problem?.detail ?? problem?.title ?? label('failed'))}
                </Alert>
              )}
              {fields.slice(0, 3).map((field) => (
                <TextField
                  key={field}
                  label={label(field)}
                  value={draft[field]}
                  multiline={field === 'description'}
                  minRows={field === 'description' ? 2 : undefined}
                  onChange={(event) => {
                    change(field, () => {
                      setDraft({ ...draft, [field]: event.target.value });
                    });
                  }}
                  error={Boolean(errorAt(field))}
                  helperText={errorAt(field)}
                  disabled={blocked}
                />
              ))}
              <TextField
                select
                label={label('city')}
                value={city}
                onChange={(event) => {
                  change('city_id', () => {
                    setCity(event.target.value);
                    setArea('university');
                  });
                }}
                error={Boolean(errorAt('city_id'))}
                helperText={errorAt('city_id')}
                disabled={blocked}
              >
                {places.cities.map((item) => (
                  <MenuItem key={item.id} value={item.id}>
                    {item.name}
                  </MenuItem>
                ))}
              </TextField>
              <TextField
                select
                label={label('area')}
                value={area}
                onChange={(event) => {
                  change('dormitory_id', () => {
                    setArea(event.target.value);
                  });
                }}
                error={Boolean(errorAt('dormitory_id') ?? errorAt('faculty_id'))}
                helperText={errorAt('dormitory_id') ?? errorAt('faculty_id')}
                disabled={blocked || !city}
              >
                <MenuItem value="university">{label('university')}</MenuItem>
                {(['dormitory', 'faculty'] as const).flatMap((kind) =>
                  places[kind === 'dormitory' ? 'dormitories' : 'faculties']
                    .filter((item) => item.city_id === city)
                    .map((item) => (
                      <MenuItem key={kind + item.id} value={`${kind}:${item.id}`}>
                        {item.name}
                      </MenuItem>
                    )),
                )}
              </TextField>
              {numberFields.map((field) => (
                <TextField
                  key={field}
                  label={label(field)}
                  value={draft[field]}
                  slotProps={{ htmlInput: { inputMode: 'numeric' } }}
                  onChange={(event) => {
                    change(field, () => {
                      setDraft({ ...draft, [field]: event.target.value });
                    });
                  }}
                  error={Boolean(errorAt(field))}
                  helperText={errorAt(field)}
                  disabled={blocked}
                />
              ))}
              <Typography variant="subtitle1">
                {label('hours')}
                {zone ? ` (${zone})` : ''}
              </Typography>
              {errorAt('hours') && <Alert severity="error">{errorAt('hours')}</Alert>}
              {hours.map((row, index) => (
                <Stack
                  key={row.key}
                  direction={{ xs: 'column', sm: 'row' }}
                  spacing={1}
                  sx={{ alignItems: { sm: 'flex-start' } }}
                >
                  <TextField
                    select
                    label={label('weekday')}
                    value={row.weekday}
                    onChange={(event) => {
                      change(`hours.${String(index)}.weekday`, () => {
                        updateHours(row, { weekday: Number(event.target.value) });
                      });
                    }}
                    error={Boolean(errorAt(`hours.${String(index)}.weekday`))}
                    helperText={errorAt(`hours.${String(index)}.weekday`)}
                    disabled={blocked}
                    sx={{ minWidth: 132 }}
                  >
                    {Array.from({ length: 7 }, (_, day) => (
                      <MenuItem key={day} value={day}>
                        {weekdays.format(Date.UTC(2024, 0, day + 1))}
                      </MenuItem>
                    ))}
                  </TextField>
                  {(['opens', 'closes'] as const).map((field) => (
                    <TextField
                      key={field}
                      label={label(field)}
                      placeholder={label('timeFormat')}
                      value={row[field]}
                      onChange={(event) => {
                        change(`hours.${String(index)}.${field}`, () => {
                          updateHours(row, { [field]: event.target.value });
                        });
                      }}
                      error={Boolean(errorAt(`hours.${String(index)}.${field}`))}
                      helperText={errorAt(`hours.${String(index)}.${field}`)}
                      disabled={blocked}
                    />
                  ))}
                  <IconButton
                    aria-label={label('removeHours')}
                    disabled={blocked}
                    onClick={() => {
                      mutation.reset();
                      setLocalErrors({});
                      setHours(hours.filter((item) => item.key !== row.key));
                    }}
                  >
                    <CloseIcon />
                  </IconButton>
                </Stack>
              ))}
              <Button
                disabled={blocked}
                onClick={() => {
                  setHours([
                    ...hours,
                    { key: crypto.randomUUID(), weekday: 0, opens: '', closes: '' },
                  ]);
                }}
              >
                {label('addHours')}
              </Button>
            </Stack>
          </DialogContent>
          <DialogActions>
            {resource?.active && (
              <Button
                color="warning"
                disabled={blocked}
                onClick={() => {
                  setConfirming(true);
                }}
              >
                {label('archive')}
              </Button>
            )}
            <Button disabled={mutation.isPending} onClick={onClose}>
              {t('ra.action.cancel')}
            </Button>
            <Button type="submit" variant="contained" disabled={blocked}>
              {t('ra.action.save')}
            </Button>
          </DialogActions>
        </form>
      )}
    </Dialog>
  );
}

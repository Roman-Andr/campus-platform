import { Button, MenuItem, Paper, Stack, TextField, Typography } from '@mui/material';
import { Temporal } from '@js-temporal/polyfill';
import { useState } from 'react';
import { HttpError, useTranslate } from 'react-admin';
import {
  editAnnouncement,
  publishAnnouncement,
  type Announcement,
  type AnnouncementCreate,
  type AnnouncementEdit,
} from '../../api/announcements';
import type { components } from '../../api/schema';
import { en } from '../../i18n/en';
import { ru } from '../../i18n/ru';
import { isProblemDetails } from '../../providers/problemDetails';
import { RequestError } from '../moderation/shared';
import { useIdempotentMutation } from '../moderation/useIdempotentMutation';

type City = components['schemas']['CityOut'];
type SaveInput = { id: string; body: AnnouncementEdit } | { body: AnnouncementCreate };

const copy = { ru: ru.app.announcements, en: en.app.announcements };
const locales = ['ru', 'en'] as const;

function localDateTime(instant: string, zone: string) {
  return Temporal.Instant.from(instant)
    .toZonedDateTimeISO(zone)
    .toPlainDateTime()
    .toString({ smallestUnit: 'minute' });
}

function pinInstant(value: string, zone: string) {
  try {
    return Temporal.PlainDateTime.from(value)
      .toZonedDateTime(zone, { disambiguation: 'reject' })
      .toInstant()
      .toString();
  } catch {
    return undefined;
  }
}

export function AnnouncementForm({
  record,
  cities,
  saved,
  reloading,
  reload,
}: {
  record?: Announcement;
  cities: City[];
  saved: () => void;
  reloading: boolean;
  reload: () => void;
}) {
  const t = useTranslate();
  // Keep the version the administrator began editing until they explicitly reload.
  const [original] = useState(record);
  const [title, setTitle] = useState(original?.title ?? '');
  const [description, setDescription] = useState(original?.description ?? '');
  const [visibility, setVisibility] = useState<AnnouncementCreate['visibility']>(
    original?.visibility ?? 'city',
  );
  const [cityId, setCityId] = useState(original?.city_id ?? '');
  const city = cities.find((item) => item.id === cityId);
  const zone = original?.city_timezone ?? city?.timezone;
  const originalDeadline = original?.pinned_until
    ? localDateTime(original.pinned_until, original.city_timezone)
    : '';
  const [deadline, setDeadline] = useState(originalDeadline);

  const mutation = useIdempotentMutation(
    (input: SaveInput, key) =>
      'id' in input
        ? editAnnouncement(input.id, input.body, key)
        : publishAnnouncement(input.body, key),
    saved,
  );
  const problem =
    mutation.error instanceof HttpError && isProblemDetails(mutation.error.body)
      ? mutation.error.body
      : undefined;
  const stale = problem?.code === 'listing_version_conflict';
  const keepDeadline = original !== undefined && deadline === originalDeadline;
  const instant = deadline && zone && !keepDeadline ? pinInstant(deadline, zone) : undefined;
  const invalidDeadline = Boolean(deadline && zone && !keepDeadline && !instant);
  const ready = Boolean(title.trim() && description.trim() && (keepDeadline || instant));
  const busy = mutation.isPending || reloading;

  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        if (!ready || busy || stale) return;
        const text = { title, description };
        if (original) {
          mutation.submit({
            id: original.id,
            body: {
              ...text,
              version: original.version,
              ...(instant && { pinned_until: instant }),
            },
          });
        } else if (instant && city) {
          mutation.submit({
            body: { ...text, visibility, city_id: city.id, pinned_until: instant },
          });
        }
      }}
    >
      <TextField
        id="announcement-title"
        label={t('app.announcements.headline')}
        value={title}
        onChange={(event) => {
          setTitle(event.target.value);
        }}
        disabled={busy}
        required
      />
      <TextField
        id="announcement-description"
        label={t('app.announcements.description')}
        value={description}
        onChange={(event) => {
          setDescription(event.target.value);
        }}
        disabled={busy}
        multiline
        minRows={3}
        required
      />
      <TextField
        id="announcement-visibility"
        label={t('app.announcements.visibility')}
        value={visibility}
        onChange={(event) => {
          setVisibility(event.target.value === 'university' ? 'university' : 'city');
        }}
        disabled={busy || Boolean(original)}
        select
      >
        <MenuItem value="city">{t('app.announcements.city')}</MenuItem>
        <MenuItem value="university">{t('app.announcements.university')}</MenuItem>
      </TextField>
      <TextField
        id="announcement-city"
        label={t(
          visibility === 'city' ? 'app.announcements.city' : 'app.announcements.referenceCity',
        )}
        helperText={
          visibility === 'university' ? t('app.announcements.referenceCityHelp') : undefined
        }
        value={cityId}
        onChange={(event) => {
          setCityId(event.target.value);
        }}
        disabled={busy || Boolean(original)}
        select
        required
      >
        {cities.map((item) => (
          <MenuItem key={item.id} value={item.id}>
            {item.name}
          </MenuItem>
        ))}
      </TextField>
      <TextField
        id="announcement-deadline"
        label={t('app.announcements.deadline')}
        type="datetime-local"
        slotProps={{ inputLabel: { shrink: true } }}
        value={deadline}
        onChange={(event) => {
          setDeadline(event.target.value);
        }}
        disabled={busy || !zone}
        required={!original || Boolean(deadline || originalDeadline)}
        error={invalidDeadline}
        helperText={
          invalidDeadline
            ? t('app.announcements.invalidTime', { zone })
            : t(zone ? 'app.announcements.timeZone' : 'app.announcements.chooseCity', { zone })
        }
      />
      <Typography variant="h6" component="h2">
        {t('app.announcements.preview')}
      </Typography>
      <Stack direction={{ xs: 'column', md: 'row' }} spacing={2}>
        {locales.map((locale) => (
          <Stack
            component={Paper}
            variant="outlined"
            lang={locale}
            key={locale}
            spacing={1}
            sx={{ flex: 1, minWidth: 0, overflowWrap: 'anywhere', p: 2 }}
          >
            <Typography variant="subtitle2" color="text.secondary">
              {copy[locale].previewLanguage}
            </Typography>
            <Typography variant="h6" component="h3">
              {title}
            </Typography>
            <Typography sx={{ whiteSpace: 'pre-wrap' }}>{description}</Typography>
            <Typography variant="body2">{copy[locale].informational}</Typography>
          </Stack>
        ))}
      </Stack>
      <RequestError error={mutation.error} />
      {stale && (
        <Button onClick={reload} disabled={busy} sx={{ alignSelf: 'start' }}>
          {t('app.announcements.loadLatest')}
        </Button>
      )}
      <Button
        type="submit"
        variant="contained"
        disabled={!ready || busy || stale}
        sx={{ alignSelf: 'start' }}
      >
        {t(original ? 'ra.action.save' : 'app.announcements.publish')}
      </Button>
    </Stack>
  );
}

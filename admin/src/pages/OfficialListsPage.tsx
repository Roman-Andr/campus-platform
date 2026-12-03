import {
  Alert,
  Button,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { type SubmitEvent, useRef, useState } from 'react';
import { HttpError, Title, useLocaleState, useTranslate } from 'react-admin';
import { useNavigate, useParams } from 'react-router-dom';
import {
  type AreaKind,
  type OfficialListForm,
  completeOfficialList,
  getCities,
  getOfficialList,
  getPlaces,
  startOfficialList,
} from '../api/affiliations';

const reportKey = (id: string) => ['official-list', id];

function Report({ id }: { id: string }) {
  const t = useTranslate();
  const report = useQuery({
    queryKey: reportKey(id),
    queryFn: ({ signal }) => getOfficialList(id, signal),
    refetchInterval: (query) => (query.state.data?.status === 'processing' ? 2_000 : false),
    retry: false,
  });
  if (report.error) {
    return (
      <Alert severity="error">
        {report.error instanceof HttpError
          ? report.error.message
          : t('app.officialLists.loadError')}
      </Alert>
    );
  }
  if (!report.data) return <Typography>{t('ra.message.loading')}</Typography>;

  const { status, failure, matched, confirmed, not_found, error_count, errors } = report.data;
  return (
    <Stack spacing={1} component="section">
      <Typography variant="h6">{t('app.officialLists.report')}</Typography>
      <Typography role="status">{t(`app.officialLists.status.${status}`)}</Typography>
      {failure && <Alert severity="error">{t(`app.officialLists.failure.${failure}`)}</Alert>}
      {status !== 'processing' && status !== 'pending' && (
        <Typography>
          {t('app.officialLists.counts', { matched, confirmed, not_found, error_count })}
        </Typography>
      )}
      {errors.length > 0 && (
        <ul>
          {errors.map(({ row, code }) => (
            <li key={row}>
              {t('app.officialLists.row', { row, error: t(`app.officialLists.rowErrors.${code}`) })}
            </li>
          ))}
        </ul>
      )}
      {error_count > errors.length && (
        <Typography>
          {t('app.officialLists.omitted', { count: error_count - errors.length })}
        </Typography>
      )}
    </Stack>
  );
}

interface UploadIntent {
  kind: AreaKind;
  area: string;
  file: File;
  startKey: string;
  completeKey: string;
  signed?: OfficialListForm;
  stored: boolean;
}

class StorageUploadError extends Error {}

export function OfficialListsPage() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const navigate = useNavigate();
  const { uploadId } = useParams();
  const queryClient = useQueryClient();
  const [city, setCity] = useState('');
  const [kind, setKind] = useState<AreaKind>('dormitory');
  const [area, setArea] = useState('');
  const [file, setFile] = useState<File>();
  const [confirming, setConfirming] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);
  const confirmationTitle = useRef<HTMLHeadingElement>(null);
  const intent = useRef<UploadIntent | undefined>(undefined);

  const cities = useQuery({
    queryKey: ['campus-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
  });
  const places = useQuery({
    queryKey: ['campus-places', kind, city, locale],
    queryFn: ({ signal }) => getPlaces(kind, city, signal),
    enabled: Boolean(city),
  });
  const upload = useMutation({
    mutationFn: async (current: UploadIntent) => {
      // Keep the returned upload and skip the storage POST once it succeeded.
      // A replay of complete can then finish the same import after a lost response.
      const signed = (current.signed ??= await startOfficialList(
        { kind: current.kind, area_id: current.area, size: current.file.size },
        current.startKey,
      ));
      if (!current.stored) {
        const form = new FormData();
        Object.entries(signed.fields).forEach(([key, value]) => {
          form.append(key, value);
        });
        form.append('file', current.file, 'affiliations.csv');
        const response = await fetch(signed.url, {
          method: 'POST',
          body: form,
          credentials: 'omit',
        }).catch(() => {
          throw new StorageUploadError();
        });
        if (!response.ok) throw new StorageUploadError();
        current.stored = true;
      }
      return completeOfficialList(signed.id, current.completeKey);
    },
    gcTime: 0,
    onSuccess: (report) => {
      setConfirming(false);
      intent.current = undefined;
      setFile(undefined);
      if (fileInput.current) fileInput.current.value = '';
      queryClient.setQueryData(reportKey(report.id), report);
      void navigate(`/official-affiliation-lists/${encodeURIComponent(report.id)}`);
    },
  });

  const prepare = (event: SubmitEvent) => {
    event.preventDefault();
    if (area && file?.size) {
      upload.reset();
      intent.current ??= {
        kind,
        area,
        file,
        startKey: crypto.randomUUID(),
        completeKey: crypto.randomUUID(),
        stored: false,
      };
      setConfirming(true);
    }
  };

  return (
    <Stack spacing={3} sx={{ maxWidth: 720, py: 2 }}>
      <Title title="app.officialLists.title" />
      <Typography variant="h5" component="h1">
        {t('app.officialLists.title')}
      </Typography>
      {(cities.isError || places.isError) && (
        <Alert severity="error">{t('app.officialLists.loadError')}</Alert>
      )}
      <Stack component="form" spacing={2} onSubmit={prepare}>
        <TextField
          id="list-city"
          select
          label={t('app.officialLists.city')}
          value={city}
          onChange={(event) => {
            setCity(event.target.value);
            setArea('');
            intent.current = undefined;
          }}
        >
          {(cities.data?.items ?? []).map((item) => (
            <MenuItem key={item.id} value={item.id}>
              {item.name}
            </MenuItem>
          ))}
        </TextField>
        <TextField
          id="list-kind"
          select
          label={t('app.officialLists.kind')}
          value={kind}
          onChange={(event) => {
            setKind(event.target.value as AreaKind);
            setArea('');
            intent.current = undefined;
          }}
        >
          <MenuItem value="dormitory">{t('app.affiliations.kind.dormitory')}</MenuItem>
          <MenuItem value="faculty">{t('app.affiliations.kind.faculty')}</MenuItem>
        </TextField>
        <TextField
          id="list-area"
          select
          label={t('app.officialLists.area')}
          value={area}
          disabled={!city || places.isPending}
          onChange={(event) => {
            setArea(event.target.value);
            intent.current = undefined;
          }}
        >
          {(places.data?.items ?? []).map((item) => (
            <MenuItem key={item.id} value={item.id}>
              {item.name}
            </MenuItem>
          ))}
        </TextField>
        <Typography>{t('app.officialLists.format')}</Typography>
        {area && (
          <Typography>
            {t('app.officialLists.areaId')} <code>{area}</code>
          </Typography>
        )}
        <label>
          {t('app.officialLists.file')}{' '}
          <input
            ref={fileInput}
            type="file"
            accept=".csv,text/csv"
            onChange={(event) => {
              setFile(event.target.files?.[0]);
              intent.current = undefined;
            }}
          />
        </label>
        <Button
          type="submit"
          variant="contained"
          disabled={!area || !file?.size}
          sx={{ alignSelf: 'start' }}
        >
          {t('app.officialLists.upload')}
        </Button>
      </Stack>
      {uploadId && <Report key={uploadId} id={uploadId} />}
      <Dialog
        open={confirming}
        onClose={() => {
          if (!upload.isPending) setConfirming(false);
        }}
      >
        <DialogTitle component="h2" ref={confirmationTitle} tabIndex={-1}>
          {t('app.officialLists.replaceTitle')}
        </DialogTitle>
        <DialogContent>
          <Typography>{t('app.officialLists.replaceText')}</Typography>
          {upload.error && (
            <Alert severity="error">
              {upload.error instanceof HttpError
                ? upload.error.message
                : t(
                    upload.error instanceof StorageUploadError
                      ? 'app.officialLists.storageError'
                      : 'app.officialLists.loadError',
                  )}
            </Alert>
          )}
        </DialogContent>
        <DialogActions>
          <Button
            disabled={upload.isPending}
            onClick={() => {
              setConfirming(false);
            }}
          >
            {t('ra.action.cancel')}
          </Button>
          <Button
            disabled={upload.isPending}
            onClick={() => {
              const current = intent.current;
              if (!current || upload.isPending) return;
              // Disabling the action would move focus outside the dialog in Chromium.
              confirmationTitle.current?.focus();
              upload.mutate(current);
            }}
          >
            {t('app.officialLists.submit')}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}

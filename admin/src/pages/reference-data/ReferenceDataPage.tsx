import { useState } from 'react';
import {
  Alert,
  Button,
  MenuItem,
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
import { useLocaleState, useTranslate } from 'react-admin';
import { Link, Navigate, useParams } from 'react-router-dom';
import { useReferenceList, type ReferenceEntry, type ReferenceKind } from '../../api/referenceData';
import { RequestError } from '../moderation/shared';
import { ReferenceEditor } from './ReferenceEditor';
import { cityName, hasCampus, kinds, referencePath } from './shared';

function ReferenceList({ kind }: { kind: ReferenceKind }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [search, setSearch] = useState('');
  const [cityId, setCityId] = useState('');
  const [domainStatus, setDomainStatus] = useState('');
  const entries = useReferenceList(kind);
  const cities = useReferenceList('cities', hasCampus(kind));
  const cityOptions = cities.data ?? [];
  const domain = kind === 'email-domains';
  const query = search.trim().toLocaleLowerCase(locale);
  const rowName = (entry: ReferenceEntry) =>
    entry.kind === 'email-domains' ? entry.domain : locale === 'ru' ? entry.name_ru : entry.name_en;
  const rows = (entries.data ?? [])
    .filter((entry) => {
      if (cityId && (!('city_id' in entry) || entry.city_id !== cityId)) return false;
      if (
        domainStatus &&
        entry.kind === 'email-domains' &&
        entry.active !== (domainStatus === 'active')
      )
        return false;
      const terms =
        entry.kind === 'email-domains'
          ? [entry.domain]
          : [entry.code, entry.name_ru, entry.name_en];
      return terms.some((term) => term.toLocaleLowerCase(locale).includes(query));
    })
    .sort((a, b) => rowName(a).localeCompare(rowName(b), locale));

  function cells(entry: ReferenceEntry) {
    if (entry.kind === 'email-domains') {
      return [
        t(`app.referenceData.accountTypes.${entry.account_type}`),
        t(`app.referenceData.${entry.active ? 'active' : 'retired'}`),
      ];
    }
    const names = [entry.name_ru, entry.name_en];
    if (entry.kind === 'cities') return [...names, entry.timezone];
    if ('city_id' in entry) return [...names, cityName(cityOptions, entry.city_id, locale)];
    return names;
  }

  const headings = domain ? ['domain', 'account_type', 'status'] : ['code', 'name_ru', 'name_en'];
  if (kind === 'cities') headings.push('timezone');
  if (hasCampus(kind)) headings.push('city_id');

  return (
    <Stack spacing={2}>
      <Stack
        direction={{ xs: 'column', sm: 'row' }}
        spacing={2}
        sx={{ alignItems: { sm: 'center' } }}
      >
        <TextField
          label={t('ra.action.search')}
          value={search}
          onChange={(event) => {
            setSearch(event.target.value);
          }}
          size="small"
        />
        {hasCampus(kind) && (
          <TextField
            select
            size="small"
            label={t('app.referenceData.fields.city_id')}
            value={cityId}
            onChange={(event) => {
              setCityId(event.target.value);
            }}
            sx={{ minWidth: 160 }}
          >
            <MenuItem value="">{t('app.referenceData.all')}</MenuItem>
            {cityOptions.map(({ id }) => (
              <MenuItem value={id} key={id}>
                {cityName(cityOptions, id, locale)}
              </MenuItem>
            ))}
          </TextField>
        )}
        {domain && (
          <TextField
            select
            size="small"
            label={t('app.referenceData.fields.status')}
            value={domainStatus}
            onChange={(event) => {
              setDomainStatus(event.target.value);
            }}
            sx={{ minWidth: 160 }}
          >
            <MenuItem value="">{t('app.referenceData.all')}</MenuItem>
            <MenuItem value="active">{t('app.referenceData.active')}</MenuItem>
            <MenuItem value="retired">{t('app.referenceData.retired')}</MenuItem>
          </TextField>
        )}
        <Button component={Link} to={referencePath(kind) + '/new'} variant="contained">
          {t('ra.action.create')}
        </Button>
      </Stack>
      <RequestError error={entries.error ?? (hasCampus(kind) ? cities.error : null)} />
      {entries.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {entries.isSuccess &&
        (rows.length === 0 ? (
          <Alert severity="info">{t('app.referenceData.empty')}</Alert>
        ) : (
          <TableContainer component={Paper}>
            <Table size="small" aria-label={t(`app.referenceData.kinds.${kind}`)}>
              <TableHead>
                <TableRow>
                  {headings.map((field) => (
                    <TableCell key={field}>{t(`app.referenceData.fields.${field}`)}</TableCell>
                  ))}
                </TableRow>
              </TableHead>
              <TableBody>
                {rows.map((entry) => (
                  <TableRow key={entry.id}>
                    <TableCell component="th" scope="row">
                      <Link to={referencePath(kind) + '/' + entry.id}>
                        {entry.kind === 'email-domains' ? entry.domain : entry.code}
                      </Link>
                    </TableCell>
                    {cells(entry).map((value, index) => (
                      <TableCell key={index}>{value}</TableCell>
                    ))}
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </TableContainer>
        ))}
    </Stack>
  );
}

export function ReferenceDataPage() {
  const { kind, entryId } = useParams();
  const activeKind = kinds.find((item) => item === kind);
  const t = useTranslate();
  if (!kind) return <Navigate to={referencePath('cities')} replace />;
  if (!activeKind) return <Alert severity="error">{t('app.referenceData.notFound')}</Alert>;
  return (
    <Stack spacing={2} sx={{ p: 2 }}>
      <Typography variant="h5" component="h1">
        {t('app.referenceData.title')}
      </Typography>
      <Stack
        component="nav"
        aria-label={t('app.referenceData.title')}
        direction="row"
        sx={{ gap: 1, flexWrap: 'wrap' }}
      >
        {kinds.map((item) => (
          <Button
            key={item}
            component={Link}
            to={referencePath(item)}
            variant={item === activeKind ? 'outlined' : 'text'}
            aria-current={item === activeKind ? 'true' : undefined}
          >
            {t(`app.referenceData.kinds.${item}`)}
          </Button>
        ))}
      </Stack>
      {entryId ? (
        <ReferenceEditor key={kind + '/' + entryId} kind={activeKind} entryId={entryId} />
      ) : (
        <ReferenceList key={kind} kind={activeKind} />
      )}
    </Stack>
  );
}

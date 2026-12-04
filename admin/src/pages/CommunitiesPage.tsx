import {
  Button,
  Checkbox,
  FormControlLabel,
  FormLabel,
  MenuItem,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Title, useLocaleState, usePermissions, useTranslate } from 'react-admin';
import { getCities, getPlaces, type AreaKind } from '../api/affiliations';
import {
  createAreaPage,
  deleteClub,
  listCommunities,
  listEditors,
  removeEditor,
  transferClub,
  uploadCommunityCover,
  type Community,
} from '../api/communities';
import { LoadMore, RequestError } from './moderation/shared';

const pagesKey = ['community-pages'] as const;

export function CommunitiesPage() {
  const t = useTranslate();
  const { permissions } = usePermissions<string[]>();
  const administrator = permissions?.includes('administrator') === true;
  const [selected, select] = useState<string>();
  const [inactiveOnly, setInactiveOnly] = useState(false);
  const query = useInfiniteQuery({
    queryKey: [...pagesKey, { inactiveOnly }],
    initialPageParam: null as string | null,
    queryFn: ({ pageParam, signal }) => listCommunities(pageParam, inactiveOnly, signal),
    getNextPageParam: ({ items }) => (items.length === 50 ? items.at(-1)?.id : undefined),
  });
  const pages = query.data?.pages.flatMap(({ items }) => items) ?? [];
  const club = pages.find((page) => page.id === selected);
  return (
    <Stack spacing={3} sx={{ maxWidth: 800, py: 2 }}>
      <Title title="app.communities.title" />
      <Typography variant="h5" component="h1">
        {t('app.communities.title')}
      </Typography>
      {administrator && <AreaPageForm />}
      <FormControlLabel
        label={t('app.communities.inactiveOnly')}
        control={
          <Checkbox
            checked={inactiveOnly}
            onChange={(_, checked) => {
              setInactiveOnly(checked);
              select(undefined);
            }}
          />
        }
      />
      <RequestError error={query.error} />
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      <Stack component="ul" spacing={1}>
        {pages.map((page) => (
          <li key={page.id}>
            {page.kind === 'club' ? (
              <Button
                onClick={() => {
                  select(page.id);
                }}
              >
                {page.name}
              </Button>
            ) : (
              page.name
            )}
            {page.frozen && <> · {t('app.communities.frozen')}</>}
            {page.inactive && <> · {t('app.communities.inactive')}</>}
          </li>
        ))}
      </Stack>
      {query.hasNextPage && (
        <LoadMore load={() => void query.fetchNextPage()} pending={query.isFetchingNextPage} />
      )}
      {club && <ClubTools key={club.id} club={club} administrator={administrator} />}
    </Stack>
  );
}

function AreaPageForm() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const cache = useQueryClient();
  const [city, setCity] = useState('');
  const [kind, setKind] = useState<AreaKind>('dormitory');
  const [area, setArea] = useState('');
  const [name, setName] = useState('');
  const [description, setDescription] = useState('');
  const [cover, setCover] = useState<File>();
  const [coverInput, resetCoverInput] = useState(0);
  const cities = useQuery({
    queryKey: ['community-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
  });
  const places = useQuery({
    queryKey: ['community-places', locale, kind, city],
    queryFn: ({ signal }) => getPlaces(kind, city, signal),
    enabled: Boolean(city),
  });
  const create = useMutation({
    mutationFn: async () =>
      createAreaPage({
        kind,
        area_id: area,
        name: name.trim(),
        description,
        cover_id: cover ? await uploadCommunityCover(cover) : undefined,
      }),
    onSuccess: () => {
      setName('');
      setDescription('');
      setCover(undefined);
      resetCoverInput((value) => value + 1);
      void cache.invalidateQueries({ queryKey: pagesKey });
    },
  });
  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        create.mutate();
      }}
    >
      <Typography variant="h6">{t('app.communities.create')}</Typography>
      <RequestError error={create.error ?? cities.error ?? places.error} />
      <TextField
        select
        label={t('app.communities.city')}
        value={city}
        onChange={(event) => {
          setCity(event.target.value);
          setArea('');
        }}
      >
        {cities.data?.items.map((item) => (
          <MenuItem key={item.id} value={item.id}>
            {item.name}
          </MenuItem>
        ))}
      </TextField>
      <TextField
        select
        label={t('app.communities.kind')}
        value={kind}
        onChange={(event) => {
          setKind(event.target.value as AreaKind);
          setArea('');
        }}
      >
        <MenuItem value="dormitory">{t('app.communities.dormitory')}</MenuItem>
        <MenuItem value="faculty">{t('app.communities.faculty')}</MenuItem>
      </TextField>
      <TextField
        select
        label={t('app.communities.area')}
        value={area}
        disabled={!city}
        onChange={(event) => {
          setArea(event.target.value);
        }}
      >
        {places.data?.items.map((item) => (
          <MenuItem key={item.id} value={item.id}>
            {item.name}
          </MenuItem>
        ))}
      </TextField>
      <TextField
        required
        label={t('app.communities.name')}
        value={name}
        onChange={(event) => {
          setName(event.target.value);
        }}
      />
      <TextField
        multiline
        label={t('app.communities.description')}
        value={description}
        onChange={(event) => {
          setDescription(event.target.value);
        }}
      />
      <FormLabel>
        {t('app.communities.cover')}{' '}
        <input
          key={coverInput}
          type="file"
          accept="image/*"
          disabled={create.isPending}
          onChange={(event) => {
            setCover(event.target.files?.[0]);
          }}
        />
      </FormLabel>
      <Button
        type="submit"
        variant="contained"
        disabled={!area || !name.trim() || create.isPending}
      >
        {t('app.communities.create')}
      </Button>
    </Stack>
  );
}

function ClubTools({ club, administrator }: { club: Community; administrator: boolean }) {
  const t = useTranslate();
  const cache = useQueryClient();
  const [recipient, setRecipient] = useState('');
  const editors = useQuery({
    queryKey: [...pagesKey, club.id, 'editors'],
    queryFn: ({ signal }) => listEditors(club.id, signal),
  });
  const save = useMutation({
    mutationFn: (action: () => Promise<unknown>) => action(),
    onSuccess: () => {
      setRecipient('');
      void cache.invalidateQueries({ queryKey: pagesKey });
    },
  });
  return (
    <Stack spacing={2}>
      <Typography variant="h6">{club.name}</Typography>
      <RequestError error={editors.error ?? save.error} />
      {club.owner_id && (
        <Typography>
          {t('app.communities.owner')} · {club.owner_id}
        </Typography>
      )}
      {editors.data?.items.map((editor) => (
        <Stack
          key={editor.id}
          direction="row"
          sx={{ alignItems: 'center', justifyContent: 'space-between' }}
        >
          <Typography>{editor.name}</Typography>
          <Button
            color="error"
            disabled={save.isPending}
            onClick={() => {
              save.mutate(() => removeEditor(club.id, editor.id));
            }}
          >
            {t('app.communities.removeEditor')}
          </Button>
        </Stack>
      ))}
      <Stack
        component="form"
        direction="row"
        spacing={1}
        onSubmit={(event) => {
          event.preventDefault();
          save.mutate(() => transferClub(club.id, recipient.trim()));
        }}
      >
        <TextField
          label={t('app.communities.recipient')}
          value={recipient}
          onChange={(event) => {
            setRecipient(event.target.value);
          }}
        />
        <Button type="submit" disabled={save.isPending || !recipient.trim()}>
          {t('app.communities.transfer')}
        </Button>
      </Stack>
      {administrator && (
        <Button
          color="error"
          disabled={save.isPending}
          onClick={() => {
            if (window.confirm(t('app.communities.confirmDelete'))) {
              save.mutate(() => deleteClub(club.id));
            }
          }}
        >
          {t('ra.action.delete')}
        </Button>
      )}
    </Stack>
  );
}

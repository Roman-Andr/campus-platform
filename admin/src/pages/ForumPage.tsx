import {
  Button,
  Checkbox,
  FormControlLabel,
  MenuItem,
  Paper,
  Stack,
  TextField,
  Typography,
} from '@mui/material';
import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { Title, useLocaleState, usePermissions, useTranslate } from 'react-admin';
import { getCities, getPlaces, type AreaKind } from '../api/affiliations';
import {
  createSection,
  forumSections,
  forumTopics,
  solvableReplies,
  updateSection,
  updateTopic,
  type ForumSection,
  type ForumTopic,
  type TopicFlags,
} from '../api/forum';
import { LoadMore, RequestError } from './moderation/shared';
import { useIdempotentMutation } from './moderation/useIdempotentMutation';

export function ForumPage() {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const { permissions } = usePermissions<string[]>();
  const administrator = permissions?.includes('administrator');
  const moderator = permissions?.includes('moderator');
  const [id, select] = useState('');
  const query = useQuery({
    queryKey: ['forum-sections'],
    queryFn: ({ signal }) => forumSections(signal),
  });
  const sections = query.data?.items ?? [];
  const section = sections.find((item) => item.id === id);
  const refresh = () => void query.refetch();
  return (
    <Stack spacing={3} sx={{ maxWidth: 850, py: 2 }}>
      <Title title="app.forum.title" />
      <Typography variant="h5" component="h1">
        {t('app.forum.title')}
      </Typography>
      <RequestError error={query.error} />
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {administrator && <SectionForm saved={refresh} />}
      <TextField
        select
        label={t('app.forum.section')}
        value={id}
        onChange={(event) => {
          select(event.target.value);
        }}
      >
        <MenuItem value="">{t('app.forum.chooseSection')}</MenuItem>
        {sections.map((item) => (
          <MenuItem key={item.id} value={item.id}>
            {locale === 'ru' ? item.name_ru : item.name}
            {item.archived ? ` · ${t('app.forum.archived')}` : ''}
          </MenuItem>
        ))}
      </TextField>
      {administrator && section && (
        <SectionForm key={section.id} section={section} saved={refresh} />
      )}
      {moderator && section && <Topics key={section.id} sectionId={section.id} />}
    </Stack>
  );
}

function SectionForm({ section, saved }: { section?: ForumSection; saved: () => void }) {
  const t = useTranslate();
  const [locale] = useLocaleState();
  const [name, setName] = useState(section?.name ?? '');
  const [nameRu, setNameRu] = useState(section?.name_ru ?? '');
  const [archived, setArchived] = useState(section?.archived ?? false);
  const [kind, setKind] = useState<AreaKind | ''>('');
  const [city, setCity] = useState('');
  const [area, setArea] = useState('');
  const cities = useQuery({
    queryKey: ['forum-cities', locale],
    queryFn: ({ signal }) => getCities(signal),
    enabled: !!kind,
  });
  const places = useQuery({
    queryKey: ['forum-places', locale, kind, city],
    queryFn: ({ signal }) => getPlaces(kind || 'dormitory', city, signal),
    enabled: !!kind && !!city,
  });
  const change = useIdempotentMutation(
    (
      values: {
        name: string;
        name_ru: string;
        archived: boolean;
        kind: AreaKind | '';
        area: string;
      },
      key,
    ) => {
      const { name, name_ru, archived, kind, area } = values;
      return section
        ? updateSection(section.id, { name, name_ru, archived }, key)
        : createSection(
            {
              name,
              name_ru,
              dormitory_id: kind === 'dormitory' ? area : null,
              faculty_id: kind === 'faculty' ? area : null,
            },
            key,
          );
    },
    () => {
      saved();
      if (!section) {
        setName('');
        setNameRu('');
        setKind('');
        setCity('');
        setArea('');
      }
    },
  );
  return (
    <Stack
      component="form"
      spacing={2}
      onSubmit={(event) => {
        event.preventDefault();
        change.submit({ name: name.trim(), name_ru: nameRu.trim(), archived, kind, area });
      }}
    >
      <Typography variant="h6">
        {t(section ? 'app.forum.editSection' : 'app.forum.createSection')}
      </Typography>
      <RequestError error={change.error ?? cities.error ?? places.error} />
      <TextField
        label={t('app.forum.nameEn')}
        required
        value={name}
        onChange={(event) => {
          setName(event.target.value);
        }}
      />
      <TextField
        label={t('app.forum.nameRu')}
        required
        value={nameRu}
        onChange={(event) => {
          setNameRu(event.target.value);
        }}
      />
      {section ? (
        <FormControlLabel
          label={t('app.forum.archived')}
          control={
            <Checkbox
              checked={archived}
              onChange={(_, checked) => {
                setArchived(checked);
              }}
            />
          }
        />
      ) : (
        <>
          <TextField
            select
            label={t('app.forum.scope')}
            value={kind}
            onChange={(event) => {
              const value = event.target.value;
              setKind(value === 'dormitory' || value === 'faculty' ? value : '');
              setCity('');
              setArea('');
            }}
          >
            <MenuItem value="">{t('app.forum.public')}</MenuItem>
            <MenuItem value="dormitory">{t('app.forum.dormitory')}</MenuItem>
            <MenuItem value="faculty">{t('app.forum.faculty')}</MenuItem>
          </TextField>
          {kind && (
            <TextField
              select
              label={t('app.forum.city')}
              value={city}
              onChange={(event) => {
                setCity(event.target.value);
                setArea('');
              }}
            >
              <MenuItem value="">{t('app.forum.chooseCity')}</MenuItem>
              {cities.data?.items.map((item) => (
                <MenuItem key={item.id} value={item.id}>
                  {item.name}
                </MenuItem>
              ))}
            </TextField>
          )}
          {kind && city && (
            <TextField
              select
              label={t('app.forum.area')}
              value={area}
              onChange={(event) => {
                setArea(event.target.value);
              }}
            >
              <MenuItem value="">{t('app.forum.chooseArea')}</MenuItem>
              {places.data?.items.map((item) => (
                <MenuItem key={item.id} value={item.id}>
                  {item.name}
                </MenuItem>
              ))}
            </TextField>
          )}
        </>
      )}
      <Button
        type="submit"
        variant="contained"
        disabled={change.isPending || !name.trim() || !nameRu.trim() || (!!kind && !area)}
      >
        {t('ra.action.save')}
      </Button>
    </Stack>
  );
}

function Topics({ sectionId }: { sectionId: string }) {
  const t = useTranslate();
  const query = useInfiniteQuery({
    queryKey: ['forum-topics', sectionId],
    initialPageParam: 0,
    queryFn: ({ pageParam, signal }) => forumTopics(sectionId, pageParam, signal),
    getNextPageParam: (last, pages) => (last.items.length === 30 ? pages.length * 30 : undefined),
  });
  const topics = query.data?.pages.flatMap(({ items }) => items) ?? [];
  return (
    <Stack spacing={2}>
      <Typography variant="h6">{t('app.forum.topics')}</Typography>
      <RequestError error={query.error} />
      {query.isPending && <Typography>{t('ra.message.loading')}</Typography>}
      {query.isSuccess && !topics.length && <Typography>{t('app.forum.empty')}</Typography>}
      {topics.map((topic) => (
        <Topic key={topic.id} topic={topic} saved={() => void query.refetch()} />
      ))}
      {query.hasNextPage && (
        <LoadMore load={() => void query.fetchNextPage()} pending={query.isFetchingNextPage} />
      )}
    </Stack>
  );
}

function Topic({ topic, saved }: { topic: ForumTopic; saved: () => void }) {
  const t = useTranslate();
  const [pin, setPin] = useState('');
  const [choosingReply, setChoosingReply] = useState(false);
  const replies = useInfiniteQuery({
    queryKey: ['forum-solvable-replies', topic.id],
    enabled: choosingReply,
    initialPageParam: 0,
    queryFn: ({ pageParam, signal }) => solvableReplies(topic.id, pageParam, signal),
    getNextPageParam: (last, pages) => (last.items.length === 30 ? pages.length * 30 : undefined),
  });
  const mutation = useIdempotentMutation(
    (flags: TopicFlags, key) => updateTopic(topic.id, flags, key),
    () => {
      setPin('');
      saved();
    },
  );
  const pinTime = pin ? new Date(pin) : undefined;
  return (
    <Stack component={Paper} variant="outlined" spacing={1} sx={{ p: 2 }}>
      <Typography variant="subtitle1" component="h3">
        {topic.title}
      </Typography>
      <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
        {topic.body}
      </Typography>
      <RequestError error={mutation.error} />
      <Stack direction="row" sx={{ flexWrap: 'wrap', gap: 1 }}>
        <Button
          disabled={mutation.isPending}
          onClick={() => {
            mutation.submit({ solved: !topic.solved });
          }}
        >
          {t(topic.solved ? 'app.forum.unsolve' : 'app.forum.solve')}
        </Button>
        <Button
          onClick={() => {
            setChoosingReply(!choosingReply);
          }}
        >
          {t('app.forum.chooseReply')}
        </Button>
        <Button
          disabled={mutation.isPending}
          onClick={() => {
            mutation.submit({ closed: !topic.closed });
          }}
        >
          {t(topic.closed ? 'app.forum.reopen' : 'app.forum.close')}
        </Button>
        {topic.pinned_until ? (
          <Button
            disabled={mutation.isPending}
            onClick={() => {
              mutation.submit({ unpin: true });
            }}
          >
            {t('app.forum.unpin')}
          </Button>
        ) : (
          <>
            <TextField
              label={t('app.forum.pinUntil')}
              type="datetime-local"
              size="small"
              slotProps={{ inputLabel: { shrink: true } }}
              value={pin}
              onChange={(event) => {
                setPin(event.target.value);
              }}
            />
            <Button
              disabled={mutation.isPending || !pinTime}
              onClick={() => {
                if (pinTime) mutation.submit({ pinned_until: pinTime.toISOString() });
              }}
            >
              {t('app.forum.pin')}
            </Button>
          </>
        )}
      </Stack>
      {choosingReply && (
        <Stack spacing={1}>
          <RequestError error={replies.error} />
          {replies.isPending && <Typography>{t('ra.message.loading')}</Typography>}
          {replies.data?.pages
            .flatMap(({ items }) => items)
            .map((reply) => (
              <Stack key={reply.id} direction="row" spacing={1} sx={{ alignItems: 'center' }}>
                <Typography sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
                  {reply.body}
                </Typography>
                <Button
                  disabled={mutation.isPending || topic.accepted_comment_id === reply.id}
                  onClick={() => {
                    mutation.submit({ accepted_comment_id: reply.id });
                  }}
                >
                  {t(
                    topic.accepted_comment_id === reply.id
                      ? 'app.forum.acceptedReply'
                      : 'app.forum.acceptReply',
                  )}
                </Button>
              </Stack>
            ))}
          {replies.hasNextPage && (
            <LoadMore
              load={() => void replies.fetchNextPage()}
              pending={replies.isFetchingNextPage}
            />
          )}
        </Stack>
      )}
    </Stack>
  );
}
